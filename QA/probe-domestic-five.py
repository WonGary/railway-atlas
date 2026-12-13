"""Exercise the native station → line entry; use isolated prefs and the existing pixel oracle."""
import argparse
import hashlib
import json
import subprocess
from pathlib import Path


def main():
    parser = argparse.ArgumentParser()
    for name in ("app", "previous", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    directory = args.app / "Contents/Resources/station-directory"
    meta = json.loads((directory / "overviews/index.json").read_bytes())
    cases = args.output
    cases.mkdir(parents=True, exist_ok=False)
    expected = [("前抚线", "抚远", 5), ("嘉镜线", "镜铁山", 4), ("延庆线", "延庆", 1),
                ("水红线", "红果", 18), ("韶山线", "韶山", 1)]
    for number, (title, entry, total) in enumerate(expected, 1):
        key = f"{number:02d}"
        dest = cases/key
        dest.mkdir()
        ref = json.loads((args.previous/key/"reference.json").read_bytes())
        assert (ref["title"], ref["station"], len(ref["names"])-1) == (title, entry, total)
        raw = (directory/"overviews"/meta["files"][title]).read_bytes()
        line = json.loads(raw)[title]
        assert ref["names"] == line["names"] and ref["pins"] == line["pins"]
        def decode(text):
            v = shift = 0
            values = []
            for c in text:
                d = ord(c)-63
                v |= (d & 31) << shift
                if d < 32:
                    values.append((v >> 1) ^ -(v & 1))
                    v = shift = 0
                else:
                    shift += 5
            x = y = 0
            points = []
            for dx,dy in zip(values[::2],values[1::2]):
                x += dx; y += dy
                points.append([y/1e5,x/1e5])
            return points
        pieces = {(a,b):decode(s) for a,b,s in line["edges"]}
        for pair, pts in zip(ref["edgeIndices"], ref["edges"]):
            assert pieces[tuple(pair)] == pts, (title, pair)
        ref.update(sha256=hashlib.sha256(raw).hexdigest(), bucket=meta["files"][title],
                   edges=list(pieces.values()), edgeIndices=list(pieces),
                   missingBaseSections=[[line["names"][i],line["names"][i+1]] for i in range(total)
                                        if not any(a<=i<b for a,b in pieces)])
        (dest/"reference.json").write_text(json.dumps(ref, ensure_ascii=False))
        prefs = dest/"prefs"; prefs.mkdir()
        subprocess.run(["/usr/bin/open","-n","-W","-a",str(args.app),"--env","CFFIXED_USER_HOME="+str(prefs),
                        "--args","-railway-atlas-workspace-mode","map","--ui-smoke",str(dest),
                        "--domestic-line-window-check","--line-focus-check"], timeout=80, check=True)
        result = dest/"line-window.json"
        state = json.loads(result.read_bytes()) if result.exists() else {}
        print(title,state.get("statusText") or state.get("stage"), flush=True)


if __name__ == "__main__":
    main()
