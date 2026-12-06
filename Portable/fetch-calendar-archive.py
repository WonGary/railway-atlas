"""Keep byte-identical public calendars locally; the fetcher takes no passenger inputs."""
import concurrent.futures
import base64
import gzip
import hashlib
import json
import subprocess
import sys
from pathlib import Path

COMMIT = "d06894b12261b07c75e54274d0731b5f4bf0dd77"
ROOT = f"https://raw.githubusercontent.com/gpx0214/gpx0214.github.io/{COMMIT}"
FILES = {
    "station.min.csv": (56882, "bc9883ce94ee1f040240bc9d7a9d9416abce8376"),
    "cr240410.min.csv": (1244564, "ac7dcdb91f6b458afa794da26adbc0b4a828eef1"),
    "cr240615.min.csv": (3378092, "6fecab68c496fd610a3c26770c51c1ed6f4ad377"),
    "cr241011.min.csv": (2392268, "07f4e76a385292c4c5633acff2c480effcdbcae2"),
    "cr250105.min.csv": (2401640, "7dd156a716f51c05e565be65a2eca1d1221a53dd"),
    "cr250410.min.csv": (2958403, "bd1456457712b8e4ddef63ae61329d23f3d695f0"),
    "cr250701.min.csv": (2637361, "c684a8b9437a959bb27e8bdf39ddef3ada31b8ea"),
    "cr251011.min.csv": (2998858, "891e78e52eba60d9d7e95f5d68d051dcc2dcd7c8"),
    "cr260126.min.csv": (2448196, "b60d28cca8e3a70b438a06a75e8ac7d7d2e221cd"),
    "cr260415.min.csv": (2759922, "97b675d5722c2ac227c99288ffc650f3eb717850"),
}


def verified(name, raw):
    size, blob = FILES[name]
    if len(raw) != size or hashlib.sha1(f"blob {size}\0".encode()+raw).hexdigest() != blob:
        raise ValueError(f"{name}: public source length or Git blob mismatch")
    return raw


def collect(folder):
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    def one(name):
        path = folder/(name+".gz")
        size, blob = FILES[name]
        if path.exists():
            with gzip.open(path, "rb") as f: raw = verified(name, f.read(size+1))
        else:
            # Immutable Git blobs have a separate cache from raw URLs (some proxies cache a byte
            # range as a whole response). Never accept a truncated / differently encoded response.
            raw = None
            for api in (True,False):
                url = f"https://api.github.com/repos/gpx0214/gpx0214.github.io/git/blobs/{blob}" if api else ROOT+"/js/"+name+"?blob="+blob
                try:
                    data = subprocess.run(["curl","-fsSL","--compressed","--proto","=https","--retry","1","--connect-timeout","10","--max-time","135",
                                           "--max-filesize",str(2*size+4096),url],check=True,stdout=subprocess.PIPE)
                    if api:
                        obj=json.loads(data.stdout)
                        if obj["encoding"]!="base64" or obj["sha"]!=blob or obj["size"]!=size: raise ValueError("unexpected git object")
                        data=base64.b64decode(obj["content"])
                    else: data=data.stdout
                    raw=verified(name,data);break
                except (subprocess.CalledProcessError,ValueError,KeyError):
                    if not api: raise
            with path.open("xb") as f: f.write(gzip.compress(raw, compresslevel=6, mtime=0))
        return name, dict(bytes=size, gitBlob=blob, sha256=hashlib.sha256(raw).hexdigest(), url=ROOT+"/js/"+name)
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool: items = dict(pool.map(one, FILES))
    receipt = dict(repository="gpx0214/gpx0214.github.io", commit=COMMIT, files=items)
    target = folder/"source.json"
    if not target.exists():
        with target.open("x") as f: json.dump(receipt, f, indent=2)
    else:
        previous = json.loads(target.read_bytes())
        if previous.get("repository") != receipt["repository"] or previous.get("commit") != COMMIT or any(
            items.get(k) != v for k, v in previous.get("files", {}).items()
        ):
            raise ValueError("source metadata conflict")
        if previous != receipt:
            pending = folder/"source.pending.json"
            with pending.open("x") as out: json.dump(receipt, out, indent=2)
            pending.replace(target)
    print(f"verified {len(items)} public source files")


if __name__ == "__main__":
    collect(Path(sys.argv[1]))
