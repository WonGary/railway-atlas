"""Verify two public historical timetable snapshots. No account or passport input."""
import argparse
import gzip
import hashlib
import json
import re
import subprocess
from datetime import datetime, timezone
from pathlib import Path

REPO = "wj0575/RailRhythm12306"
COMMIT = "d5f07f8973418cf88f5251d76aaadfe5ef571369"
FILES = {
    "20250118": [("no", 390755, "0eee384122f6e07bf5bd54513182448f518b1f59"),
                 ("train", 32801611, "7c66bfc99a517df70500db0c08063b5a12a54e74")],
    "20250122": [("no", 426466, "ec1ddcf53789f01cbb102f4c243966dfb544733d"),
                 ("train", 35133596, "acd695afa40a3a4336f092420a6e30ab6d718dc5")],
}

def no_duplicates(pairs):
    result = {}
    for k, v in pairs:
        if k in result:
            raise ValueError("duplicate field or service")
        result[k] = v
    return result

def get(folder, name, size, blob):
    url = f"https://raw.githubusercontent.com/{REPO}/{COMMIT}/train_data/{name}"
    dest = folder / (name + ".gz")
    def verify(raw):
        return len(raw) == size and hashlib.sha1(f"blob {size}\0".encode() + raw).hexdigest() == blob
    if dest.exists():
        with gzip.open(dest, "rb") as f:
            raw = f.read(size + 1)
    else:
        for endpoint in (url + "?blob=" + blob, url,
                         f"https://cdn.jsdelivr.net/gh/{REPO}@{COMMIT}/train_data/{name}"):
            try:
                raw = subprocess.check_output(["curl", "--proto", "=https", "--proto-redir", "=https", "-fsSL",
                    "--compressed", "--max-time", "45", "--max-filesize", str(size + 1), endpoint], timeout=48)
            except subprocess.SubprocessError:
                continue
            if verify(raw):
                break
        else:
            raise ValueError("no verified copy of " + name)
    if not verify(raw):
        raise ValueError("source hash mismatch: " + name)
    parsed = json.loads(raw, object_pairs_hook=no_duplicates)
    if not isinstance(parsed, dict):
        raise ValueError("unexpected source structure")
    if not dest.exists():
        with dest.open("xb") as f:
            with gzip.GzipFile(filename="", fileobj=f, mode="wb", compresslevel=6, mtime=0) as writer:
                writer.write(raw)
    return parsed, dict(url=url, gitBlob=blob, rawBytes=size, sha256=hashlib.sha256(raw).hexdigest())

def archive(root, day):
    folder = root / day
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    files = {}
    tables = {}
    for kind, size, blob in FILES[day]:
        name = kind + "_list" + day + ".json"
        tables[kind], files[name] = get(folder, name, size, blob)
    stops, names = tables["train"], tables["no"]
    labelled = {v for v in names.values() if isinstance(v,str) and re.fullmatch("[a-zA-Z0-9]{12}",v)}
    good = set()
    for key, seq in stops.items():
        if (isinstance(seq,list) and 2 <= len(seq) <= 300 and
            all(isinstance(s,dict) and isinstance(s.get("station_name"),str) and s["station_name"].strip() and
                s.get("station_train_code") and str(s.get("station_no","")).isdigit() for s in seq) and
            len(set(int(s["station_no"]) for s in seq)) == len(seq) and
            all(int(a["station_no"]) < int(b["station_no"]) for a,b in zip(seq,seq[1:]))):
            good.add(key)
    result = dict(kind="archived-public-passenger-stop-lists", source=REPO, commit=COMMIT,
        sampleDate=f"{day[:4]}-{day[4:6]}-{day[6:]}", sampledFrom="date in publisher's file name",
        firstVerifiedUTC=datetime.now(timezone.utc).isoformat(timespec="seconds"),
        files=files, aliasRows=len(names), uniqueListedKeys=len(labelled), storedServiceKeys=len(stops),
        withNumberedStops=len(good), listedKeysWithoutOrderedStops=len(labelled-good),
        storedWithoutOrderedStops=len(set(stops)-good),
        limitations="Files may be incomplete. Public passenger stops, not operating-line geometry or an original Lulu database.")
    receipt = folder / "source.json"
    if receipt.exists():
        prior=json.loads(receipt.read_bytes())
        if any(prior.get(k)!=v for k,v in result.items() if k!="firstVerifiedUTC"):
            raise ValueError("archive differs from its receipt")
    else:
        with receipt.open("x") as f:
            json.dump(result,f,ensure_ascii=False,indent=2)
            f.write("\n")
    print(result["sampleDate"],"listed",len(labelled),"stored",len(stops),"ordered",len(good),flush=True)

if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("output",type=Path)
    p.add_argument("dates",nargs="*",help="20250118 and/or 20250122 (default: both)")
    args=p.parse_args()
    if any(day not in FILES for day in args.dates):p.error("only the pinned January samples are supported")
    for day in args.dates or FILES:
        archive(args.output,day)
