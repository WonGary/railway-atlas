"""Download only the version marker, stops and non-daily list of each explicitly pinned edition."""
import argparse, base64, importlib.util, json, os, subprocess, tempfile
from pathlib import Path

spec = importlib.util.spec_from_file_location("builder", Path(__file__).with_name("build-train-lookup-snapshots.py"))
builder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builder)

def fetch(root):
    root.mkdir(parents=True, exist_ok=True)
    for tag,day,commit,rdat,ndt in builder.PINNED:
        url=f"https://raw.githubusercontent.com/undef-i/CRTransfer/{commit}/data/"
        marker=root/f"{tag}-version.txt"
        if marker.exists(): version=marker.read_text().strip()
        else:
            api=f"https://api.github.com/repos/undef-i/CRTransfer/contents/data/version?ref={commit}"
            try:
                result=json.loads(subprocess.check_output(["curl","-fsSL","--max-time","12",api]))
                version=base64.b64decode(result["content"],validate=False).decode().strip()
            except (subprocess.CalledProcessError,ValueError,KeyError):
                version=subprocess.check_output(["curl","-fsSL","--retry","1","--max-time","20",url+"version"]).decode().strip()
        if version!=day.replace("-",""): raise ValueError(f"{tag}: edition marker {version}")
        if not marker.exists():
            with marker.open("x") as f: f.write(version+"\n")
        for name,pin in (("rdat",rdat),("ndt",ndt)):
            final=root/f"{tag}-{name}.json"
            if final.exists(): builder.verified(final,pin); continue
            with tempfile.TemporaryDirectory(dir=root) as folder:
                temp=Path(folder)/name
                subprocess.run(["curl","-fsSL","--retry","2","--max-time","300","--max-filesize",str(pin[0]),"-o",str(temp),url+name+".json"],check=True)
                builder.verified(temp,pin)
                os.link(temp,final)
        print(day,commit)

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("folder",type=Path);fetch(p.parse_args().folder)
