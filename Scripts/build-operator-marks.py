"""Compile the versioned operator artwork into identical, offline client bundles."""
import argparse
import base64
import collections
import hashlib
import json
import re
import struct
import unicodedata
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / "Design/OperatorMarks"
WEB = ROOT / "Web"
MOBILE = ROOT / "Sources/RailwayAtlas/Resources"
TARGETS = [WEB / "data/operator-marks.json", MOBILE / "operator-marks.json"]


def normalize(name):
    value = unicodedata.normalize("NFKC", name).lower().replace("–", "-").replace("—", "-")
    return " ".join(value.split())


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def compile_catalog(full=False):
    catalog = json.loads((LIB / "catalog.json").read_bytes())
    ids, aliases, images = set(), {}, set()
    known = {}
    output = []
    for row in catalog:
        code = row["id"]
        require(re.fullmatch(r"[a-z][a-z0-9-]*", code) and code not in ids, f"Invalid or duplicate ID {code}")
        ids.add(code)
        for field in ("source", "reference"):
            url = urlsplit(row[field])
            require(url.scheme in ("http", "https") and url.hostname and not url.username and not url.password, code)
        require(row["aliases"] and row["region"] and row["category"] and row["origin"], code)
        for name in row["aliases"]:
            key = normalize(name)
            require(key and not re.search("[;；\\n]", name), f"Bad alias {name}")
            require(known.setdefault(key, code) == code, f"Ambiguous alias {key}")
        require(type(row["included"]) is bool and row["sourceTerms"], "Incomplete source terms: "+code)
        if row["included"]:
            require(row["sourceTerms"].startswith(("CC", "Unlicense", "Simple Icons", "标注为公有领域")), "Review source terms: "+code)
        if not row["included"] and not full:
            continue
        for name in row["aliases"]:
            aliases[normalize(name)] = code
        f = LIB / "logos" / (code + ".png")
        data = f.read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        require(digest == row["sha256"] and digest not in images, f"Bad or duplicate asset {code}")
        images.add(digest)
        require(data[:8] == bytes.fromhex("89504e470d0a1a0a") and data[12:16] == b"IHDR", code)
        w,h = struct.unpack(">II", data[16:24])
        require(0 < w <= 512 and 0 < h <= 512, code)
        output.append(dict(id=code, aliases=row["aliases"], png=base64.b64encode(data).decode(), width=w, height=h))
    require({p.stem for p in (LIB / "logos").glob("*.png")} <= ids, "Image list differs from catalog")
    return catalog, output, aliases


def summary(names, aliases):
    all_names = [s.strip() for s in names if s and s.strip()]
    missing = collections.Counter()
    for value in all_names:
        parts = [s for s in re.split("[;；]", value) if s.strip()]
        if not parts or any(normalize(s) not in aliases for s in parts):
            missing[value] += 1
    return dict(labelled=len(all_names), matched=len(all_names)-sum(missing.values()),
                missing=dict(missing.most_common()))


def audit(aliases):
    root=WEB / "data"
    result={}
    def count(name, rows):
        result[name] = {"total":len(rows)}
        for key in ("network","operator"):
            result[name][key] = summary((r.get(key) for r in rows), aliases)
    bundled = json.loads((root / "china-metro-overview.json").read_bytes())
    count(bundled["sourceDate"], [r["route"]["tags"] for r in bundled["records"]])
    feed=root / "metro-updates"
    manifest=json.loads((feed / "manifest.json").read_bytes())
    rows=[]
    for item in manifest["chunks"]:
        blob=(feed / (item["hash"]+".json")).read_bytes()
        require(hashlib.sha256(blob).hexdigest()==item["hash"],item["city"])
        rows.extend(r["route"]["tags"] for r in json.loads(blob))
    count(manifest["sourceDate"],rows)
    details = sorted((root / "metro").glob("*.json"))
    count("detail", [r for f in details for r in json.loads(f.read_bytes()).get("routes",[])])
    result["detail"]["files"] = len(details)
    for country in ["fr","nl"]:
        runs=json.loads((WEB/"station-directory/major"/(country+".json")).read_bytes())["runs"]
        result[country]={"total":len(runs),"operator":summary((r[7] for r in runs),aliases)}
    return result


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--check",action="store_true")
    parser.add_argument("--full",action="store_true",help="Include locally supplied review artwork")
    parser.add_argument("--audit",type=Path)
    args=parser.parse_args()
    catalog, output, aliases=compile_catalog(args.full)
    data=(json.dumps(output,ensure_ascii=False,separators=(",",":"))+"\n").encode()
    sources = [{k:v for k,v in row.items() if k!="aliases"} | {"name":row["aliases"][0]}
               for row in catalog if row["included"] or args.full]
    files={p:data for p in TARGETS}
    files[WEB/"licenses/operator-marks.json"]=(json.dumps(sources,ensure_ascii=False,indent=2)+"\n").encode()
    files[MOBILE/"operator-marks-licenses.json"]=files[WEB/"licenses/operator-marks.json"]
    for path,body in files.items():
        if args.check:
            require(path.read_bytes()==body,"Stale file "+str(path.relative_to(ROOT)))
        else:
            path.write_bytes(body)
    print(len(output),"marks,",len(aliases),"unique aliases,",len(data),"bytes per client")
    if args.audit:
        args.audit.write_text(json.dumps(audit(aliases),ensure_ascii=False,indent=2)+"\n")


if __name__=="__main__":
    main()
