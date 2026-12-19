"""Prepare the portable Web overlay and the unsigned input to the offline signer."""
import argparse, hashlib, json, plistlib, subprocess, zipfile
from pathlib import Path

def digest(data):
    return hashlib.sha256(data).hexdigest()

def package(path):
    return {"name":path.name,"bytes":path.stat().st_size,"sha256":digest(path.read_bytes())}

def git(*args):
    return subprocess.check_output(["git", *args])

def tree(ref):
    files={}
    for part in git("ls-tree","-r","-z",ref,"--","Web/").split(b"\0"):
        if not part: continue
        info,name=part.split(b"\t",1)
        name=name.decode()[4:]
        if any(s.startswith(".") for s in name.split("/")): continue
        assert info.split()[0] in (b'100644',b'100755')
        files[name]=info.split()[-1]
    return files

def canonical(hashes):
    data=json.dumps(hashes,sort_keys=True,ensure_ascii=False,separators=(",",":"))
    return data.replace("&",r"\u0026").replace("<",r"\u003c").replace(">",r"\u003e").encode()

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("previous",help="Previous release tag or immutable commit")
    parser.add_argument("out",type=Path)
    parser.add_argument("--receipts",type=Path,help="CI directory containing mac-payload.json and Web PWA receipt")
    args=parser.parse_args()
    out=args.out
    out.mkdir(exist_ok=True,parents=True)
    old=plistlib.loads(git("show",args.previous+":Config/Info.plist"))
    current=plistlib.loads(Path("Config/Info.plist").read_bytes())
    version,build=current["CFBundleShortVersionString"],int(current["CFBundleVersion"])
    before=tree(args.previous)
    after=tree("HEAD")
    ledger={}
    patch=out/f"Railway-Atlas-{version}-Web-Update.zip"
    with zipfile.ZipFile(patch,"w",compression=zipfile.ZIP_DEFLATED) as z:
        for name,oid in sorted(after.items()):
            data=(Path("Web")/name).read_bytes()
            assert hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest().encode()==oid,name
            ledger[name]=digest(data)
            if before.get(name)!=oid:z.writestr("Web/"+name,data)
        z.writestr("update-files.json",canonical(ledger))
    record=dict(schema=1,version=version,build=build,base=old['CFBundleShortVersionString']+"-"+old['CFBundleVersion'],
                tree=digest(canonical(ledger)),patch=package(patch))
    if args.receipts:
        commit=git("rev-parse","HEAD").decode().strip()
        for field,path in [('portable',f'Railway-Atlas-{version}-Web-PWA-payload.json'),('mac','mac-payload.json')]:
            receipt=json.loads((args.receipts/path).read_bytes())
            assert receipt['sourceCommit']==commit and receipt['status']=='passed' and receipt['version']==version and receipt['build']==build
            record[field]=dict(name=receipt['filename'],bytes=receipt['bytes'],sha256=receipt['sha256'])
    (out/'payload.json').write_bytes(canonical(record))
    print(len(ledger),'resources',patch.name,patch.stat().st_size)
