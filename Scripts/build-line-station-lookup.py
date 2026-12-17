"""Resolve railway POIs against the frozen line occurrences, never interpolate a pin.
Run before build-line-overviews.py. All input files are local, auditable snapshots.
"""
import argparse
import collections
import functools
import importlib.util
import math
import re
from line_station_sources import BASE, DIR, EVIDENCE, EXTRA, INPUT, SPELLINGS, extra_forms, order_key, read, save
import json
from pathlib import Path

RAIL_CLASSES = {"Q55488", "Q4663385", "Q55493", "Q142364030", "Q65227640"}
URBAN_CLASSES = {"Q928830", "Q2175765"}


def metres(a, b):
    return 111195 * math.hypot(a[0]-b[0], (a[1]-b[1])*math.cos(math.radians((a[0]+b[0])/2)))


def compatible_line(title, line):
    if not line or "地铁" in line or "轻轨" in line:
        return False
    def norm(t):
        return re.sub(r"(?:铁路|线)$", "", t).replace("高速铁路", "高速")
    return norm(title) == norm(line) or (
        re.search(r"线[东西南北]段$", title) and norm(title[:-2]) == norm(line))


def eligible(ref, source, name):
    if source == "wd":
        if not (set(ref["kinds"]) & RAIL_CLASSES) or set(ref["kinds"]) & URBAN_CLASSES:
            return False
        if ref["lines"] and all(re.search("地铁|轻轨|有轨电车", s) for s in ref["lines"]):
            return False
    if name.endswith("所") and source != "wd":
        return bool(set(ref["kinds"]) & {"junction", "signal_box", "crossing_box", "station", "service_station"})
    return True


def km_between(stops, a, b):
    a, b = sorted((a, b))
    km = [s[1] for s in stops[a:b+1]]
    if any(x is None for x in km) or any(y < x for x, y in zip(km, km[1:])):
        return None  # some directories switch to single-interval mileages
    return km[-1] - km[0]


def fits(p, q, km):
    if km is None or km <= 0 or km > 90:
        return False
    distance = metres(p, q)
    return max(0, km*320-1800) <= distance <= km*1100+1700


def adjacent(stops, pins, i, p, strong):
    matches = []
    for direction in (-1, 1):
        j = next((j for j in range(i+direction, len(pins) if direction == 1 else -1, direction)
                  if pins[j] is not None), None)
        if j is None:
            continue
        km = km_between(stops, i, j)
        if km is None or km <= 0 or km > 90:
            continue
        if not fits(p, pins[j], km):
            return None
        matches.append(km)
    if len(matches) == 2 and min(matches) <= 45:
        return "between"
    if matches and min(matches) <= (30 if strong else 18):
        return "neighbour"
    return None


def path_points(s):
    pos = [0, 0]; axis = shift = val = 0
    for c in s:
        v = ord(c)-63
        val |= (v & 31) << shift
        if v >= 32:
            shift += 5
        else:
            pos[axis] += (val >> 1) ^ -(val & 1)
            axis ^= 1; val = shift = 0
            if not axis:
                yield pos[1]/1e5, pos[0]/1e5


def segment(p, a, b):
    scale = math.cos(math.radians(p[0]))
    x, y = (a[1]-p[1])*scale, a[0]-p[0]
    dx, dy = (b[1]-a[1])*scale, b[0]-a[0]
    norm = dx*dx+dy*dy
    t = min(1, max(0, -(x*dx+y*dy)/norm)) if norm else 0
    return 111195*math.hypot(x+t*dx, y+t*dy)


def resolve(title, stops, pins, i, candidates, parts, peer_points, on_named_track, other_candidates):
    name = stops[i][0]
    scored = []
    for source, r in candidates:
        p = r["p"]
        by_line = any(compatible_line(title, n) for n in r["lines"])
        # A named railway POI, plus an independently associated physical line,
        # verified line geometry, or position in the measured stop sequence.
        strong = name.endswith("所") and any(s.endswith("线路所") for s in r["names"])
        loc = adjacent(stops, pins, i, p, strong)
        on_track = any(segment(p, a, b) < 850 for path in parts for a,b in zip(path, path[1:]))
        if by_line:
            method, rank = "line", 0
        elif on_track:
            method, rank = "track", 1
        elif on_named_track(p):
            method, rank = "named-track", 1
        elif loc:
            method, rank = loc, 2
        elif any(metres(p, q) < 450 for q in peer_points.get(name, ())):
            # For a short connecting line with no internal data, independently
            # identify both ends on other lines and verify their separation.
            ok = False
            for j in (i-1, i+1):
                if not 0 <= j < len(stops) or stops[j][0] == name:
                    continue
                peer = peer_points.get(stops[j][0], ())
                if peer and all(metres(peer[0], q) < 450 for q in peer) and fits(p, peer[0], km_between(stops,i,j)):
                    ok = True
            if not ok:
                continue
            method, rank = "connecting-lines", 3
        elif strong and len(stops) <= 4:
            # Two distinct, independently surveyed junctions that the directory
            # pairs at the same mileage. Require a unique local pair for the
            # other end too; unrelated stations in the same city do not qualify.
            pair_ok = False
            for j in (i-1, i+1):
                if not 0 <= j < len(stops) or stops[j][0] == name or not stops[j][0].endswith("所"):
                    continue
                other = [q["p"] for _, q in other_candidates[stops[j][0]]
                         if any(lbl.endswith("线路所") for lbl in q["names"])]
                km = km_between(stops, i, j)
                if (other and km and 0 < km <= 35 and all(metres(other[0],q) < 500 for q in other)
                        and abs(metres(p,other[0])-km*1000) <= max(1500, km*300)):
                    pair_ok = True
            if not pair_ok:
                continue
            method, rank = "junction-pair", 3
        else: continue
        # Prefer a labelled railway position over a station-area centroid.
        scored.append((rank, {"osm":0, "wd":1, "site":2}[source], r["ref"], method, r))
    if not scored:
        return None
    scored.sort(key=lambda x:x[:3])
    best = scored[0]
    if any(metres(best[4]["p"], other[4]["p"]) > 500 for other in scored if other[0] == best[0] or best[0] > 0):
        return None
    return {"name": name, "p": best[4]["p"], "ref": best[2], "match": best[3], "state": best[4].get("state", "")}


def measured_stops(stops, pins):
    """Some directories give km from origin, others give the length into each stop."""
    raw = [s[1] for s in stops]
    if not raw or raw[0] != 0 or any(k is None or k < 0 for k in raw):
        return [(name, None) for name,_ in stops]
    if all(a <= b for a,b in zip(raw, raw[1:])):
        return stops
    # Only recognise per-leg distances on a line with several independently
    # located adjacent pairs. A single mileage reset is not a change of format.
    pivot = next(j for j in range(1,len(raw)) if raw[j]<raw[j-1])
    prefix_evidence = [j for j in range(1,pivot) if pins[j-1] and pins[j] and
                       fits(pins[j-1],pins[j],raw[j]-raw[j-1]) and
                       (raw[j]>90 or not fits(pins[j-1],pins[j],raw[j]))]
    # 宁蓉线, for example, switches from cumulative to per-leg marks along its route.
    split = pivot if len(prefix_evidence)>=3 else 1
    tested = [fits(pins[j-1],pins[j],raw[j]) for j in range(split,len(stops))
              if pins[j-1] and pins[j] and 0<raw[j]<=90]
    tail_ok = sum(b<a for a,b in zip(raw[split-1:],raw[split:]))>=2 and len(tested)>=5 and sum(tested)>=.8*len(tested)
    out = list(stops[:split]) if split>1 else [(stops[0][0],0)]
    distance = raw[split-1]
    for (name,_), km in zip(stops[split:],raw[split:]):
        distance += km; out.append((name,distance if tail_ok else None))
    return out


def line_family(title):
    return re.sub(r"(?:铁路|线)$","",re.sub(r"线(?:[^线()（）]{1,6}段|[（(][^()（）]+[)）])$","线",title))


def residual(title, stops, pins, i, options, paths, on_named_track, peers):
    name = stops[i][0]
    neighbours = {stops[j][0] for j in (i-1,i+1) if 0<=j<len(stops)}
    anchors = []
    for step in (-1,1):
        j = next((j for j in range(i+step, len(stops) if step==1 else -1, step) if pins[j]), None)
        if j is not None:
            km = km_between(stops,i,j)
            if km and 0 < km <= 90:
                anchors.append((pins[j],km))
    answers = []
    for source,r in options:
        p = r["p"]
        if not all(fits(p,q,km) for q,km in anchors):
            continue
        nearest = min((k for _,k in anchors), default=math.inf)
        witness = [(t,other) for t,ref,q,other in peers.get(name,())
                   if t != title and (ref == r["ref"] or metres(q,p)<120)]
        explicit = any(line_family(t)==line_family(title) for t in r["lines"])
        shared_leg = any(neighbours & other for _,other in witness)
        same_rail = on_named_track(p) or any(segment(p,a,b)<450 for path in paths for a,b in zip(path,path[1:]))
        junction = any(n.endswith("线路所") for n in r["names"]) and (
            source=="wd" or bool(set(r["kinds"]) & {"junction","signal_box","service_station"}))
        if not anchors:
            # Only a short, explicitly paired connector. Both endpoints need
            # independently surveyed sites on other lines; a lone peer is insufficient.
            if len(stops)!=2 or not witness: continue
            other = peers.get(stops[1-i][0], ())
            km = km_between(stops,0,1)
            if not other or not km or not 0<km<=25: continue
            if any(metres(other[0][2],q)>350 for _,_,q,_ in other): continue
            if abs(metres(p,other[0][2])-km*1000)>max(1500,km*300): continue
            reason,rank="two-surveyed-ends",2
        elif explicit: reason,rank = "line-and-mileage",0
        elif shared_leg: reason,rank = "shared-leg",1
        elif same_rail: reason,rank = "survey-and-track",2
        elif len(anchors)==2 and nearest<=45: reason,rank = "survey-between",3
        elif witness and nearest<=45: reason,rank = "survey-and-interchange",3
        elif junction and nearest<=18: reason,rank = "junction-and-mileage",3
        else: continue
        answers.append((rank,{"osm":0,"wd":1,"site":2}[source],r["ref"],reason,r))
    if not answers: return None
    answers.sort(key=lambda a:a[:3])
    rank,_,ref,reason,r = answers[0]
    # Only an explicit line relation or a shared leg can distinguish two
    # surveyed points in the same neighbourhood. Never average their locations.
    if any(metres(r["p"],s["p"])>500 for rk,_,_,_,s in answers if rank>=2 or rk<=rank):
        return None
    return {"name":name,"p":r["p"],"ref":ref,"match":reason,"state":r.get("state","")}


def main(base_dir):
    baseline = read(BASE)
    evidence = read(EVIDENCE)
    directory = json.loads((DIR.parent/"national.js").read_text().split(" = ",1)[1].rstrip(";\n "))
    index = read(base_dir/"index.json")
    if index.get("stationLookup"):
        raise ValueError("Use an unaugmented pack generated with build-line-overviews.py --base.")
    assert baseline["edition"] == directory["edition"] == index["edition"] == evidence["edition"]
    catalog = dict(directory["lines"]); groups = {}
    rows = {}
    known = collections.defaultdict(list)
    source = collections.defaultdict(list)
    for service, records in evidence["results"].items():
        for name, refs in records.items():
            for r in refs:
                if eligible(r, service, name):
                    source[name].append((service, r))
    spec = importlib.util.spec_from_file_location("overview", INPUT.parent/"build-line-overviews.py")
    ov = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(ov)
    tracks = ov.Tracks(DIR.parent.parent/"data/rail/detail")
    aliases = read(INPUT/"corridors.json")["trackNames"]
    @functools.lru_cache(maxsize=512)
    def track_test(title):
        # Only surveyed *named* ways, not tracks pulled in through graph connectivity.
        samples = []
        for k in {ov.key(name) for name in [title,*aliases.get(title, [])]}:
            for x,y,encoded in tracks.by_name.get(k, ()):
                path = list(ov.pairs(encoded,x,y))
                for a,b in zip(path,path[1:]):
                    count = max(1, math.ceil(math.dist(a,b)/130))
                    samples.extend((a[0]+(b[0]-a[0])*j/count,a[1]+(b[1]-a[1])*j/count) for j in range(count))
                if path: samples.append(path[-1])
        tree = ov.cKDTree(samples) if samples else None
        return lambda p: tree is not None and tree.query(ov.xy(p))[0]*(40030230/ov.WORLD)*math.cos(math.radians(p[0])) < 400
    for title, base in baseline["lines"].items():
        file = index["files"][title]
        if file not in groups:
            groups[file] = read(base_dir/file)
        row = groups[file][title]
        names = [s[0] for s in catalog[title]]
        assert row["names"] == names and order_key(names) == base["order"]
        assert all(names[i] == n for i,n in base["missing"])
        # Re-run against the original holes even if the checkout has been rebuilt.
        pins = list(row["pins"])
        for i,_ in base["missing"]:
            pins[i] = None
        edges = [(a,b,list(path_points(s))) for a,b,s in row["edges"]]
        rows[title] = (pins, edges, {})
    # First use the original anchors and measured rails. On later passes, freshly
    # confirmed stops can identify neighbours. Never mark a mere name hit as a pin.
    for step in range(5):
        new = []
        for title, (pins, edges, matches) in rows.items():
            stops = catalog[title]
            for i,name in baseline["lines"][title]["missing"]:
                if i in matches:
                    continue
                accepted = resolve(title,stops,pins,i,source[name], [path for a,b,path in edges if a<=i<=b],
                                   known, track_test(title), source)
                if accepted:
                    new.append((title,i,accepted))
        if not new:
            break
        for title,i,r in new:
            rows[title][0][i] = r["p"]; rows[title][2][i] = r
            if r["match"] != "connecting-lines":
                known[r["name"]].append(r["p"])
    # Preserve the first pass and its source identities. Only revisit holes.
    extra = read(EXTRA); spellings = read(SPELLINGS)
    assert extra["edition"] == spellings["edition"] == baseline["edition"]
    extra_by_name = collections.defaultdict(list)
    for provider,table in extra["results"].items():
        for name,items in table.items():
            extra_by_name[name].extend((provider,r) for r in items if eligible(r,provider,name))
    measurement = {t:measured_stops(catalog[t],v[0]) for t,v in rows.items()}
    peers = collections.defaultdict(list)
    def remember(t,i,r):
        s = catalog[t]
        peers[r["name"]].append((t,r["ref"],r["p"],{s[j][0] for j in (i-1,i+1) if 0<=j<len(s)}))
    for t,(_,_,m) in rows.items():
        for i,r in m.items(): remember(t,i,r)
    for _ in range(5):
        additions = []
        for t,(pins,edges,matched) in rows.items():
            for i,n in baseline["lines"][t]["missing"]:
                if i in matched: continue
                permitted=extra_forms(n,spellings["entries"],t)
                options=source[n]+[(s,r) for s,r in extra_by_name[n] if permitted.intersection(r["names"])]
                hit=residual(t,measurement[t],pins,i,options,[p for a,b,p in edges if a<i<b],track_test(t),peers)
                if hit: additions.append((t,i,hit))
        if not additions: break
        for t,i,r in additions:
            rows[t][0][i]=r["p"]; rows[t][2][i]=r; remember(t,i,r)
    matches = {t: {"order":baseline["lines"][t]["order"], "items":m}
               for t,(_,_,m) in rows.items() if m}
    km_overrides = {t:[km for _,km in s] for t,s in measurement.items()
                    if [km for _,km in s] != [km for _,km in catalog[t]]}
    save(INPUT/"station-matches.json", {"edition":baseline["edition"], "lines":matches,"lookupKilometres":km_overrides})
    print("Verified:", sum(len(m["items"]) for m in matches.values()), "occurrences on", len(matches), "lines")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--overviews", type=Path, default=DIR)
    main(parser.parse_args().overviews)
