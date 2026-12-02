"""Compare original telecodes in public January service calendars with the stop lists. Offline."""
import argparse
import collections
import csv
import datetime
import importlib.util
import io
import json
import re
from pathlib import Path


def sibling(filename):
    spec = importlib.util.spec_from_file_location(filename, Path(__file__).with_name(filename + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def check(calendars, published, dec, mar):
    rr = sibling("check-railrhythm-january")
    cal = rr.cal
    interesting = {"K1666": "65000K166608", "K610": "410000K6100L"}
    names = collections.defaultdict(set)
    for row in csv.reader(io.StringIO(cal.read(calendars, "station.min.csv"))):
        if len(row) >= 2:
            names[row[1]].add(row[0])
    unique = {k: next(iter(v)) for k, v in names.items() if len(v) == 1}
    source = cal.read(calendars, "cr250105.min.csv")
    start, end = cal.calday("250105"), cal.calday("250410")
    by_key = collections.defaultdict(list)
    for block in source.replace("\r\n", "\n").strip().split("\n\n"):
        rows = list(csv.reader(io.StringIO(block)))
        heads = [r for r in rows if r and rr.KEY.fullmatch(r[0])]
        for head in heads:
            if head[0] not in interesting.values():
                continue
            stops = [r for r in rows if r and r not in heads]
            by_key[head[0]].append((cal.calendar(head[2] if len(head) > 2 else "", start, end),
                cal.names(head), tuple(r[0] for r in stops), tuple(map(tuple, cal.timetable(stops, unique)))))
    checked = {}
    for day in sorted(rr.rr.FILES):
        labels, schedules = rr.local_snapshot(published, day)
        offset = (datetime.datetime.strptime(day, "%Y%m%d").date()-start).days
        for name, key in interesting.items():
            active = {(codes, tt) for days, ns, codes, tt in by_key[key] if days[offset] == "1" and name in ns}
            if len(active) != 1 or labels.get(name) != key:
                raise ValueError("ambiguous or inactive service")
            codes, tt = next(iter(active))
            if tt != rr.stop_profile(schedules[key]) or any(not re.fullmatch("[A-Z]{3}", c) for c in codes):
                raise ValueError("stop times or telecodes do not match")
            if any(unique.get(c) != stop[0] for c, stop in zip(codes, tt)):
                raise ValueError("ambiguous station name")
            value = {"publicKey": key, "stopCount": len(tt), "first": [codes[0], tt[0][0]],
                     "last": [codes[-1], tt[-1][0]]}
            if name in checked and checked[name] != value:
                raise ValueError("two samples disagree")
            checked[name] = value
    # These two later primary data extracts are not a January service-specific routing witness.
    import hashlib
    later = {}
    for file, edition, digest in [(dec,"2025-12-19","8d03a81ad62548e5133a0e2cc0c7a9e5711ab3344c711db3cb21aa016cc285ff"),
                                   (mar,"2026-03-28","d6e88ada63972c6fd0e296b23739d0d455680a1f8be9c0145555e132724c420f")]:
        raw = file.read_bytes()
        if hashlib.sha256(raw).hexdigest() != digest: raise ValueError("unexpected routing file")
        data = json.loads(raw)
        if data["edition"] != edition: raise ValueError("routing edition mismatch")
        routing = data["routing"]
        routes = [r for r in routing["routes"] if r["id"] == interesting["K1666"]]
        if len(routes) != 1: raise ValueError("ambiguous later service")
        r = routes[0]; lines = {v["id"]: v for v in routing["lines"]}
        dest = checked["K1666"]["last"]
        last = lines[r["parts"][-1]["lineID"]]
        choices = [[s["code"],s["kilometre"]] for s in last["stations"] if s["name"] == r["end"]]
        if r["end"] != dest[1] or sum(c == dest[0] for c,_ in choices) != 1:
            raise ValueError("later topology does not contain the historical terminal code uniquely")
        later[edition] = {"sha256":digest, "lines":[lines[p["lineID"]]["name"] for p in r["parts"]],
                          "lastLineSameNameEntries":choices}
    return {"editionCalendar": "2025-01-05", "calendarCommit": cal.sources.COMMIT,
            "calendarBlob":cal.sources.FILES["cr250105.min.csv"][1],
            "stopListCommit": rr.rr.COMMIT, "checkedOriginDays":sorted(rr.rr.FILES),
            "publicServiceExamples":checked, "K1666LaterTopologies":later,
            "scope":"Endpoint code and dated public stop times only. No proof of the January alignment or track geometry; no passport input."}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ["calendar", "public_january", "december_lulu", "march_topology", "new_receipt"]:
        parser.add_argument(name,type=Path)
    a = parser.parse_args()
    result=check(a.calendar,a.public_january,a.december_lulu,a.march_topology)
    with a.new_receipt.open("x",encoding="utf-8") as f:
        json.dump(result,f,ensure_ascii=False,indent=2); f.write("\n")
    print(result["publicServiceExamples"])
