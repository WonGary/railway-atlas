"""Freeze the missing *occurrences* and refresh evidence for just their names.

Run from the checkout: python3 Scripts/line_station_sources.py freeze|fetch
No map tiles or entire upstream databases are downloaded. Refresh is resumable.
"""
import argparse
import collections
import datetime
import hashlib
import json
import re
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DIR = ROOT / "Web/station-directory/overviews"
INPUT = ROOT / "Scripts/line-overview-inputs"
BASE = INPUT / "station-gaps-20261124.json"
EVIDENCE = INPUT / "station-candidates.json"
EXTRA = INPUT / "station-extra-candidates.json"
SPELLINGS = INPUT / "station-spellings.json"
OSM = "https://qlever.dev/api/osm-planet"
WD = "https://qlever.dev/api/wikidata"
META = {
    "osm": [OSM, "© OpenStreetMap contributors, ODbL-1.0"],
    "site": [OSM, "© OpenStreetMap contributors, ODbL-1.0; station areas and lifecycle tags"],
    "wd": [WD, "Wikidata, CC0-1.0"],
}


def read(path):
    return json.loads(path.read_bytes())


def save(path, obj):
    text = json.dumps(obj, ensure_ascii=False, separators=(",", ":"), sort_keys=True, allow_nan=False) + "\n"
    tmp = path.with_suffix(".part")
    tmp.write_text(text, encoding="utf8")
    tmp.replace(path)


def freeze():
    if BASE.exists():
        raise SystemExit("Baseline already exists; do not overwrite it with a newer result.")
    index = read(DIR / "index.json")
    gaps = {}
    for f in sorted(set(index["files"].values())):
        for title, row in read(DIR / f).items():
            missing = [[i, n] for i, (n, p) in enumerate(zip(row["names"], row["pins"])) if p is None]
            if missing:
                gaps[title] = {"count": len(row["names"]), "missing": missing,
                               "order": order_key(row["names"])}
    save(BASE, {"edition": index["edition"], "lines": gaps})


def order_key(names):
    return hashlib.sha256("\n".join(names).encode()).hexdigest()


def variants(name):
    forms = {name, name + "站"}
    if name.endswith("所") and not name.endswith("线路所"):
        forms.update({name[:-1] + "线路所", name[:-1] + "线路所站"})
    return forms


def extra_forms(name, spellings, title=None):
    forms = set()
    if not name.endswith("所"):
        forms.update(name + suffix for suffix in ("线路所", "乘降所", "乘降点", "信号所"))
    entry = spellings.get(name, {})
    if title is None or title in entry.get("lines", []):
        for alternative in entry.get("forms", []):
            forms.update(variants(alternative))
    return forms - variants(name)


def candidates(extra=False):
    snapshots = [read(EVIDENCE)]
    if extra:
        snapshots.append(read(EXTRA))
    if any(s["edition"] != snapshots[0]["edition"] for s in snapshots):
        raise ValueError("Station candidate editions differ")
    return [table for s in snapshots for table in s["results"].values()]


def literal(s):
    return json.dumps(s, ensure_ascii=False)


def osm_query(forms):
    return """
PREFIX k:<https://www.openstreetmap.org/wiki/Key:>
PREFIX osm:<https://www.openstreetmap.org/>
PREFIX geo:<http://www.opengis.net/ont/geosparql#>
SELECT DISTINCT ?obj ?name ?kind ?point WHERE {
 VALUES ?name { %s }
 VALUES ?key { k:name k:alt_name k:old_name k:official_name k:short_name
 <https://www.openstreetmap.org/wiki/Key:name:zh> <https://www.openstreetmap.org/wiki/Key:name:zh-Hans> }
 VALUES ?kind { "station" "halt" "junction" "yard" "signal_box" "crossing_box" "service_station" }
 ?obj a osm:node; ?key ?name; k:railway ?kind; geo:hasGeometry/geo:asWKT ?point.
 FILTER NOT EXISTS { VALUES ?urban { "subway" "light_rail" "monorail" "tram" } ?obj k:station ?urban. }
 FILTER NOT EXISTS { ?obj k:subway "yes". FILTER NOT EXISTS { ?obj k:train "yes". } }
}""" % " ".join(map(literal, sorted(forms)))


def wd_query(forms):
    return """
PREFIX wdt:<http://www.wikidata.org/prop/direct/>
PREFIX rdfs:<http://www.w3.org/2000/01/rdf-schema#>
PREFIX skos:<http://www.w3.org/2004/02/skos/core#>
SELECT DISTINCT ?obj ?name ?kind ?point ?line WHERE {
 VALUES ?name { %s }
 VALUES ?key { rdfs:label skos:altLabel }
 ?obj ?key ?name; wdt:P625 ?point; wdt:P31 ?kind.
 OPTIONAL { ?obj wdt:P81 ?road. ?road rdfs:label ?line. FILTER(LANG(?line)="zh") }
}""" % " ".join(literal(s) + "@" + lang for s in sorted(forms) for lang in ("zh", "zh-hans", "zh-cn"))


def site_query(forms):
    return """
PREFIX k:<https://www.openstreetmap.org/wiki/Key:>
PREFIX geo:<http://www.opengis.net/ont/geosparql#>
PREFIX geof:<http://www.opengis.net/def/function/geosparql/>
SELECT DISTINCT ?obj ?name ?kind (geof:centroid(?shape) AS ?point) ?state WHERE {
 VALUES ?name { %s }
 VALUES ?state { k:railway <https://www.openstreetmap.org/wiki/Key:disused:railway>
 <https://www.openstreetmap.org/wiki/Key:abandoned:railway>
 <https://www.openstreetmap.org/wiki/Key:razed:railway> <https://www.openstreetmap.org/wiki/Key:construction:railway>
 <https://www.openstreetmap.org/wiki/Key:proposed:railway> }
 ?obj k:name ?name; ?state ?kind; geo:hasGeometry/geo:asWKT ?shape.
 FILTER (?kind IN ("station","halt","junction","yard","signal_box","service_station"))
 FILTER NOT EXISTS { VALUES ?urban { "subway" "light_rail" "monorail" "tram" } ?obj k:station ?urban. }
 FILTER NOT EXISTS { ?obj k:subway "yes". FILTER NOT EXISTS { ?obj k:train "yes". } }
}""" % " ".join(map(literal, sorted(forms)))


def unpack(s):
    return json.JSONDecoder().raw_decode(s)[0]


def fetch(provider, refresh, extra=False):
    baseline = read(BASE)
    names = sorted({n for row in baseline["lines"].values() for _, n in row["missing"]})
    target = EXTRA if extra else EVIDENCE
    store = read(target) if target.exists() else {"edition": baseline["edition"], "sources": META, "results": {}}
    if store["edition"] != baseline["edition"]:
        raise ValueError("Edition mismatch")
    forms_for = variants
    if extra:
        spellings = read(SPELLINGS)
        matches = read(INPUT / "station-matches.json")
        assert spellings["edition"] == matches["edition"] == baseline["edition"]
        # Refresh previously queried names too, even after their coordinates ship.
        remaining = {n for title,row in baseline["lines"].items() for i,n in row["missing"]
                     if str(i) not in matches["lines"].get(title, {}).get("items", {})}
        previous = {n for table in store["results"].values() for n in table}
        forms_for = lambda n: extra_forms(n, spellings["entries"])
        names = [n for n in names if n in remaining | previous and forms_for(n)]
    fetched = store["results"].setdefault(provider, {})
    todo = [n for n in names if refresh or n not in fetched]
    if provider == "site":
        todo = [n for n in todo if not store["results"].get("osm", {}).get(n)]
    store["sources"] = META
    size = 8 if provider != "osm" else 24  # stay below the public endpoint's URL limit
    for offset in range(0, len(todo), size):
        batch = todo[offset:offset+size]
        labels = collections.defaultdict(list)
        for n in batch:
            for label in forms_for(n):
                labels[label].append(n)
        query = {"osm": osm_query, "site": site_query, "wd": wd_query}[provider](labels)
        cmd = ["curl", "-fsSL", "--connect-timeout", "6", "--max-time", "27", "--get",
               "--data-urlencode", "query="+query, "--data-urlencode", "action=tsv_export", META[provider][0]]
        text = subprocess.check_output(cmd, text=True)
        header, *rows = text.splitlines()
        if header != "?obj\t?name\t?kind\t?point"+{"wd": "\t?line", "site": "\t?state", "osm": ""}[provider]:
            raise ValueError("Unexpected response")
        group = {n: {} for n in batch}
        for row in rows:
            obj, name, kind, point, *line = row.split("\t")
            m = re.fullmatch(r"POINT\(([-.\d]+) ([-.\d]+)\)", point)
            if not m:
                continue
            lon, lat = map(float, m.groups())
            if not 72 < lon < 137 or not 17 < lat < 55:
                continue
            ref = (obj.rstrip(">").rsplit("/", 1)[1] if provider == "wd"
                   else "/".join(obj.rstrip(">").rsplit("/", 2)[-2:]))
            label = unpack(name)
            for n in labels[label]:
                k = (ref, lat, lon)
                v = group[n].setdefault(k, {"ref": ref, "p": [lat, lon], "names": set(), "kinds": set(), "lines": set()})
                v["names"].add(label)
                v["kinds"].add(kind.rstrip(">").rsplit("/", 1)[1] if provider == "wd" else unpack(kind))
                if provider == "site" and line:
                    v["state"] = line[0].rstrip(">").rsplit("Key:", 1)[-1]
                if provider == "wd" and line and line[0]:
                    v["lines"].add(unpack(line[0]))
        for n, values in group.items():
            fetched[n] = [{k: sorted(a) if isinstance(a, set) else a for k, a in v.items()}
                          for _, v in sorted(values.items())]
        store.setdefault("retrievedUTC", {})[provider] = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
        save(target, store)
        print(provider, len(fetched), "/", len(names), sum(bool(v) for v in fetched.values()), "names with candidates", flush=True)
        time.sleep(.2)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["freeze", "fetch"])
    parser.add_argument("--provider", choices=META, action="append")
    parser.add_argument("--refresh", action="store_true")
    parser.add_argument("--extra", action="store_true", help="Query longer station names and scoped spellings for unresolved positions")
    args = parser.parse_args()
    if args.action == "freeze":
        freeze()
    else:
        for service in args.provider or META:
            fetch(service, args.refresh, args.extra)
