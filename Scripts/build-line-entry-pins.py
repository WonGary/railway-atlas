"""Build a read-only station index for opening the map before selecting a line.
Use the shipped, independently sourced coordinates; never feed this output back
into the line builder. Run after building a full edition of the line overviews.
"""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KINDS = {"station", "halt", "junction", "yard", "signal_box", "crossing_box", "service_station"}


def read(p):
    return json.loads(p.read_bytes())


def point(p):
    if not isinstance(p, list) or len(p) != 2 or not all(type(x) in (int, float) and math.isfinite(x) for x in p):
        return None
    return tuple(round(x, 6) for x in p) if 0 < p[0] < 65 and 65 < p[1] < 145 else None


def build(directory, inputs):
    overview = directory / "overviews"
    idx = read(overview / "index.json")
    national = json.loads((directory / "national.js").read_text().split(" = ", 1)[1].rstrip(";\n "))
    lines = {title: [n for n, _ in stops] for title, stops in national["lines"]}
    proven = read(inputs / "station-matches.json")
    if set(idx["files"]) != set(lines) or idx["edition"] != national["edition"] or proven["edition"] != idx["edition"]:
        raise ValueError("Incomplete or mismatched station directory edition")
    base = {r["name"] for r in read(directory / "map-points.json")}
    named, referenced, known_positions = defaultdict(set), defaultdict(set), defaultdict(set)
    inactive = set()
    for name, rows in read(inputs / "osm-stations.json")["nodes"].items():
        for osm_id, lat, lon, kind in rows:
            p = point([lat, lon])
            if p and kind in KINDS:
                named[name, p].add((kind, f"node/{osm_id}"))
                known_positions[name].add(p)
    for file in ("station-candidates.json", "station-extra-candidates.json"):
        snap = read(inputs / file)
        if snap["edition"] != idx["edition"]:
            raise ValueError("Candidate snapshot edition mismatch")
        for provider, table in snap["results"].items():
            for name, records in table.items():
                for r in records:
                    p, ref = point(r["p"]), r["ref"]
                    if not p:
                        continue
                    if r.get("state", "") not in ("", "railway"):
                        inactive.add(ref)
                        continue
                    kinds = KINDS.intersection(r["kinds"])
                    if provider == "wd" and "Q55488" in r["kinds"] and not {"Q928830", "Q2175765"}.intersection(r["kinds"]):
                        kinds = {"station"}
                    if kinds:
                        known_positions[name].add(p)
                    for k in kinds:
                        referenced[name, p, ref].add((k, ref))
    positions, evidence = defaultdict(set), defaultdict(set)
    unavailable = set()
    for file in sorted(set(idx["files"].values())):
        for title, record in read(overview / file).items():
            names = record["names"]
            if idx["files"][title] != file or names != lines[title] or len(record["pins"]) != len(names):
                raise ValueError(f"Wrong station order: {title}")
            match = proven["lines"].get(title, {})
            if match and match["order"] != hashlib.sha256("\n".join(names).encode()).hexdigest():
                raise ValueError(f"Stale evidence: {title}")
            for i, (name, raw) in enumerate(zip(names, record["pins"])):
                if name in base:
                    continue
                p = point(raw)
                if not p:
                    unavailable.add(name)
                    continue
                positions[name].add(p)
                attributed = record.get("stationSources", {}).get(str(i))
                if attributed:
                    item = match.get("items", {}).get(str(i), {})
                    ref, method, state = attributed
                    if (name, p, ref, method, state) != (item.get("name"), point(item.get("p")), item.get("ref"), item.get("match"), item.get("state")):
                        raise ValueError(f"Source mismatch: {title}/{name}")
                    if state not in ("", "railway"):
                        unavailable.add(name)
                    evidence[name].update(referenced[name, p, ref])
                evidence[name].update(named[name, p])
    result, skipped = [], Counter()
    for name in sorted(positions.keys() | unavailable):
        points = positions[name]
        if name in unavailable:
            skipped["unlocatedOrInactiveOccurrence"] += 1
            continue
        if len(points) != 1 or len(known_positions[name] | points) != 1:
            skipped["multipleLocations"] += 1
            continue
        witnesses = sorted(evidence[name])
        if len(witnesses) != 1 or witnesses[0][1] in inactive:
            skipped["noUniqueActiveWitness"] += 1
            continue
        kind, ref = witnesses[0]
        result.append({"n": name, "p": list(next(iter(points))), "k": kind, "r": ref})
    return {"schema": 1, "edition": idx["edition"], "rows": result}, dict(skipped)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--directory", type=Path, default=ROOT / "Web/station-directory")
    parser.add_argument("--inputs", type=Path, default=ROOT / "Scripts/line-overview-inputs")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    product, skipped = build(args.directory, args.inputs)
    out = args.directory / "line-entry-pins.json"
    text = json.dumps(product, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n"
    if args.check:
        if out.read_text() != text:
            raise SystemExit("line-entry-pins.json differs; rebuild the full edition")
    else:
        out.write_text(text)
    print(json.dumps({"included": len(product["rows"]), "held": skipped}, sort_keys=True))
