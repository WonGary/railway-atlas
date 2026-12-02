"""Verify two dated views of the Shide main tracks. No private journey is an input."""
import argparse
import hashlib
import json
import runpy
from pathlib import Path

lib = runpy.run_path(str(Path(__file__).with_name("build-passport-mapped-lines.py")))
dates = ("2025-01-01", "2025-02-01")
# Each is a response to a bounded historical query, not an undated map extract.
hashes = ("74178de3a55fe9b35ec6ad886de693bd1e70959a7468fcbb6b83c2d904e5b26f",
          "a27e62d23711b3a555ea2579d2dc5ad180f63cf781657e192b96158e400c9326")
stations = ("晋州", "辛集")


def build(january, february, topology, directory_points):
    views = []
    for date, fingerprint, path in zip(dates, hashes, (january, february)):
        raw = path.read_bytes()
        if hashlib.sha256(raw).hexdigest() != fingerprint:
            raise ValueError("not the archived public response")
        data = json.loads(raw)
        rows = data["elements"]
        if (data.get("remark") or data["version"] != .6 or len(rows) != 67
                or len({r["id"] for r in rows}) != len(rows)
                or any(w["timestamp"] > date + "T00:00:00Z" for w in rows)):
            raise ValueError("invalid historical way set")
        views.append(sorted((w["id"], w["version"], w["nodes"], w["geometry"], w["tags"]) for w in rows))
    if views[0] != views[1]:
        raise ValueError("the two sets of ways, node coordinates or track identities differ")
    raw = topology.read_bytes()
    if hashlib.sha256(raw).hexdigest() != "d6e88ada63972c6fd0e296b23739d0d455680a1f8be9c0145555e132724c420f":
        raise ValueError("not the verified March 2026 routing-only table")
    (line,) = (l for l in json.loads(raw)["routing"]["lines"] if l["name"] == "石德线")
    ss = line["stations"]
    i, j = ([k for k, s in enumerate(ss) if s["name"] == name] for name in stations)
    if len(i) != 1 or len(j) != 1 or j[0] != i[0]+1:
        raise ValueError("stations are not uniquely adjacent in the operational table")
    nodes = [[s["name"], s["code"], s["kilometre"]-ss[i[0]]["kilometre"]] for s in ss[i[0]:j[0]+1]]
    if nodes != [["晋州", "JXP", 0], ["辛集", "ENP", 21]]:
        raise ValueError("unexpected telegraph codes or mileage")
    pins = []
    for name in stations:
        (station,) = (s for s in json.loads(directory_points.read_bytes()) if s["id"] == "national:"+name)
        coord = station["coordinate"]
        pins.append((name, coord["latitude"], coord["longitude"]))
    curves = lib["chains"](rows, pins, "石德线", "0373")
    lengths = [lib["length"](c[0]) for c in curves]
    if len(curves) != 2 or any(abs(m-21000) > 500 for m in lengths):
        raise ValueError("expected both continuous, mutually agreeing main tracks of about 21 km")
    paths = sorted({tuple((round(x*1e7), round(y*1e7)) for x, y in c[0]) for c in curves})
    return {"version": 1, "start": dates[0], "end": dates[1],
            "attribution": "© OpenStreetMap contributors · ODbL 1.0",
            "sourceSHA256": list(hashes), "pieces": [{"line": "石德线", "nodes": nodes, "paths": paths}]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for k in ["january", "february", "topology", "directory_points", "new_output"]:
        parser.add_argument(k, type=Path)
    a = parser.parse_args()
    result = build(a.january, a.february, a.topology, a.directory_points)
    raw = json.dumps(result, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    with a.new_output.open("xb") as f:
        f.write(raw)
    print("verified", len(result["pieces"][0]["paths"]), "main tracks;", hashlib.sha256(raw).hexdigest())
