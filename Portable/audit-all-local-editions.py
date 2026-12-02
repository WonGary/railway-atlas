"""Re-run all locally available passenger timetables without touching the passport or network."""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

SIGNED_DATABASES = {
    "2025-12-19": "8d03a81ad62548e5133a0e2cc0c7a9e5711ab3344c711db3cb21aa016cc285ff",
    "2026-07-11": "7425061901bfc71da988085dea77eeb09555ed6fffbe035acdaf8afc003f6ffd",
}
DATE = re.compile(r"\d{4}-\d{2}-\d{2}\Z")
DIR = re.compile(r"(\d{4}-\d{2}-\d{2})(?:-([a-f0-9]{6,64}))?(?:\.json)?\Z")


def load_json(path, limit):
    if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= limit:
        raise ValueError("来源不是大小合适的本地普通文件")
    with path.open("rb") as f:
        raw = f.read(limit + 1)
    if len(raw) > limit:
        raise ValueError("来源在读取期间变大")
    return json.loads(raw), hashlib.sha256(raw).hexdigest()


def key(item):
    # Display metadata and JSON key ordering may vary; every route, validity day,
    # service field and within-array order is part of the identity.
    public={k:item[k] for k in ("version","edition","stationCount","services","routing")}
    return hashlib.sha256(json.dumps(public, ensure_ascii=False, sort_keys=True, separators=(",",":")).encode()).hexdigest()


def audit(checker, paths, library, old, parent, july=None):
    if not checker.is_file() or checker.is_symlink() or not paths.is_dir() or not (library/"lulutong.json").is_file():
        raise ValueError("请确认全国检查程序、安装包内的 paths 目录和当前时刻库均存在")
    subprocess.run(["/usr/bin/codesign","--verify","--strict",checker],check=True)
    parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if parent.is_symlink(): raise ValueError("结果位置不能是符号链接")
    run = Path(tempfile.mkdtemp(prefix="全国时刻版次-", dir=parent))
    print("结果目录：",run,flush=True)
    entries=[("现用库", library/"lulutong.json", None)]
    archive=library/"LuluEditions"
    blocked=[]; topology=[]
    if archive.exists():
        if archive.is_symlink(): raise ValueError("不读取链接的快照目录")
        for p in sorted(archive.iterdir()):
            if p.name.startswith("."): continue
            m=DIR.fullmatch(p.name)
            if not m or p.is_symlink():
                blocked.append({"entry":p.name,"reason":"版次名无效或为符号链接"}); continue
            if p.is_dir(): f=p/"lulutong.json"
            elif p.suffix==".json": f=p
            else: blocked.append({"entry":p.name,"reason":"格式不支持"}); continue
            entries.append((p.name,f,m[1]))
    # The optional July snapshot is for the checker only, outside the app's
    # active timetable directory. Never promote a tested file into that directory.
    if old.is_file() or old.is_symlink(): entries.append(("独立归档 2025-12-19",old,"2025-12-19"))
    if july is not None: entries.append(("独立归档 2026-07-11",july,"2026-07-11"))
    extra=library/"LuluRoutingEditions"
    if extra.is_dir() and not extra.is_symlink():
        for f in sorted(extra.glob("*.json")):
            item,_=load_json(f,16_000_000)
            if item.get("kind")=="routing-only" and item.get("edition")==f.stem and DATE.fullmatch(f.stem):
                topology.append(f.stem)
            else: blocked.append({"entry":f.name,"reason":"仅经由资料的版次、类型或文件名不符"})
    tested={}; outputs=[]; duplicates=[]; start=time.monotonic()
    def measure(mode, resource, filename, edition=None, expected=None):
        result=run/filename
        subprocess.run([checker,mode,paths,resource,"-",result],check=True)
        data,_=load_json(result,32_000_000)
        count=data["rows" if mode=="national" else "services"]
        if (data["mode"]!=mode or not DATE.fullmatch(data["edition"]) or
            sum(data["counts"].values())!=count or not count or
            (edition is not None and (edition!=data["edition"] or expected!=count))):
            raise ValueError("检查程序没有遍历完整服务清单")
        return {"edition": data["edition"], "catalog": "GTFS" if mode=="national" else "路路通",
                "complete":data["counts"].get("complete",0), "services":count,
                "seconds":round(data["seconds"],2), "receipt":filename}
    outputs.append(measure("national","-","gtfs.json"))
    for label,file,day in entries:
        try:
            data, raw_sha=load_json(file,80_000_000)
            edition=data["edition"]
            if not DATE.fullmatch(edition) or (day is not None and day!=edition):
                raise ValueError("版次与归档目录不一致")
            if label.startswith("独立归档 ") and (file.parent.is_symlink() or raw_sha!=SIGNED_DATABASES[day]):
                raise ValueError("与已验签的独立归档不符")
            signature=key(data)
            if signature in tested:
                duplicates.append({"edition":edition,"entry":label,"sameAs":tested[signature]}); continue
            n=len(data["services"])
            outputs.append(measure("lulu-all",file,f"lulu-{edition}-{signature[:12]}.json",edition,n))
            tested[signature]=label
        except (ValueError,OSError,KeyError,subprocess.CalledProcessError) as exc:
            blocked.append({"entry":label,"reason":str(exc)})
    summary={"scope":"每项有效服务取一个有效始发日，检查始发至终到的连续轨迹。不同版次不相加；不验证当天实际开行。",
             "wallSeconds":round(time.monotonic()-start,2), "editions":outputs, "identicalInputs":duplicates,
             "routingOnlyNoTimetable":topology, "notTested":blocked}
    with (run/"summary.json").open("x",encoding="utf-8") as f:
        json.dump(summary,f,ensure_ascii=False,indent=2); f.write("\n")
    for item in outputs:
        print(item["catalog"],item["edition"],str(item["complete"])+"/"+str(item["services"]),flush=True)
    if blocked: raise ValueError("有未成功检查的资料，见 summary.json")
    return run


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    for n in ("checker","paths","library","signed_historical","new_output_parent"):
        parser.add_argument(n,type=Path)
    parser.add_argument("--signed-july",type=Path,help="单独验过签的 2026-07-11 转换库，不写入 App")
    args=parser.parse_args()
    os.umask(0o077)
    try: audit(args.checker,args.paths,args.library,args.signed_historical,args.new_output_parent,args.signed_july)
    except (ValueError,OSError,subprocess.CalledProcessError) as exc: sys.exit(str(exc))
