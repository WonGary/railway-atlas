"""Index original GTFS leg geometry by its published operating corridor. No passport input."""
import argparse
import collections
import hashlib
import json
from pathlib import Path


def corridor(nodes, lines, a, b):
    km = nodes[a][1]
    if a < b:
        parts = [(nodes[i][0], nodes[i][1] - km, lines[i] if i < b else "") for i in range(a, b + 1)]
    else:
        parts = [(nodes[i][0], km - nodes[i][1], lines[i - 1] if i > b else "") for i in range(a, b - 1, -1)]
    return "\n".join(f"{name}\t{k}\t{line}" for name, k, line in parts)


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def build(base, planfiles, out):
    index = json.loads((base / "index.json").read_bytes())
    inputs = [json.loads(p.read_bytes()) for p in planfiles]
    shapes, geometries, pairs = {}, [], collections.defaultdict(lambda: collections.defaultdict(set))
    counts = collections.Counter()
    for filename in sorted(set(index["groups"].values())):
        group = json.loads((base / filename).read_bytes())
        for rows in group["trains"].values():
            for row in rows:
                matches = [p[row["id"]] for p in inputs if row["id"] in p]
                plan = next((p for p in matches if digest(corridor(p["nodes"], p["lines"], 0, len(p["nodes"]) - 1)) == row.get("r")), None)
                if plan is None:
                    continue
                nodes, lines, stops = plan["nodes"], plan["lines"], plan["stops"]
                if [nodes[i][0] for i in stops] != [index["names"][s[0]] for s in row["s"]]:
                    raise ValueError("route fingerprint and timetable disagree")
                counts["verifiedTripPlans"] += 1
                for i, g in enumerate(row["p"]):
                    if g < 0 or row["k"][i] != 1 or not (a := group["paths"][g]):
                        continue
                    counts["sourceLegs"] += 1
                    if a not in shapes:
                        shapes[a] = len(geometries)
                        geometries.append(a)
                    ref = shapes[a] + 1
                    x, y = stops[i:i + 2]
                    for start, end, signed in [(x, y, ref), (y, x, -ref)]:
                        if nodes[start][0] == nodes[end][0]:
                            continue
                        txt = corridor(nodes, lines, start, end)
                        pairs[nodes[start][0] + "\x1f" + nodes[end][0]][digest(txt)].add(signed)
    result = dict(version=1, edition=index["edition"],
                  indexSHA256=hashlib.sha256((base / "index.json").read_bytes()).hexdigest(),
                  source="China Railway GTFS · Jeremy Gao; original published geometry, kind 1; route fingerprints from bundled atlas.",
                  shapes=geometries, pairs={pair: {key: sorted(v) for key, v in sorted(opt.items())} for pair, opt in sorted(pairs.items())})
    with out.open("x") as f:
        json.dump(result, f, ensure_ascii=False, separators=(",", ":"))
    print(dict(counts, uniqueShapes=len(geometries), directedPairs=len(pairs), bytes=out.stat().st_size))


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("paths", type=Path)
    cli.add_argument("output", type=Path)
    cli.add_argument("plans", type=Path, nargs="+")
    args = cli.parse_args()
    build(args.paths, args.plans, args.output)
