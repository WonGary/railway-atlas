"""Refresh the small OSM station supplement, not map tiles or passenger data.

Usage: python3 Scripts/fetch-line-overview-stations.py DIRECTORY OUTPUT [LINE ...]
Only look up names absent from the station map, or, with LINE, that line's names.
"""
import datetime
import json
import re
import subprocess
import sys
import time
from pathlib import Path

ENDPOINT = "https://qlever.dev/api/osm-planet"
PREFIX = ("PREFIX k:<https://www.openstreetmap.org/wiki/Key:> "
          "PREFIX osm:<https://www.openstreetmap.org/> PREFIX geo:<http://www.opengis.net/ont/geosparql#> ")
QUERY = """SELECT DISTINCT ?s ?n ?r ?wkt WHERE {
 VALUES ?n { NAMES } VALUES ?r { "station" "halt" "junction" "yard" "signal_box" }
 ?s a osm:node; k:name ?n; k:railway ?r; geo:hasGeometry/geo:asWKT ?wkt.
 FILTER NOT EXISTS { VALUES ?urban { "subway" "light_rail" "monorail" "tram" } ?s k:station ?urban. }
 FILTER NOT EXISTS { ?s k:subway "yes". FILTER NOT EXISTS { ?s k:train "yes". } }
}"""


def main(directory, output, titles):
    national = json.loads((directory / "national.js").read_text().split(" = ", 1)[1].rstrip(";\n "))
    pins = {p["name"] for p in json.loads((directory / "map-points.json").read_text())}
    names = sorted({s[0] for t, stops in national["lines"] if not titles or t in titles
                    for s in stops if titles or s[0] not in pins})
    result = json.loads(output.read_text()) if output.exists() else {
        "source": ENDPOINT, "license": "© OpenStreetMap contributors, ODbL 1.0", "nodes": {}}
    for offset in range(0, len(names), 52):
        batch = names[offset:offset+52]
        literals = sorted({v for n in batch for v in (n, n+"站")})
        query = PREFIX + QUERY.replace("NAMES", " ".join(json.dumps(n, ensure_ascii=False) for n in literals))
        cmd = ["curl", "-fsSL", "--connect-timeout", "6", "--max-time", "35", "--get",
               "--data-urlencode", "query="+query, "--data-urlencode", "action=tsv_export", ENDPOINT]
        text = subprocess.check_output(cmd, text=True)
        lines = text.splitlines()
        if not lines or lines[0].split("\t") != ["?s", "?n", "?r", "?wkt"]:
            raise ValueError("Unexpected SPARQL response")
        found = {n: [] for n in batch}
        for row in lines[1:]:
            ref, label, kind, wkt = row.split("\t")
            point = re.fullmatch(r"POINT\(([-.\d]+) ([-.\d]+)\)", wkt)
            if not point:
                continue
            lon, lat = map(float, point.groups())
            if not (72 < lon < 137 and 17 < lat < 55):
                continue
            name = json.loads(label)
            name = name if name in found else name.removesuffix("站")
            if name in found:
                found[name].append([int(ref.rstrip(">").split("/")[-1]), lat, lon, json.loads(kind)])
        result["nodes"].update({k: sorted(v) for k, v in found.items()})
        result["retrievedUTC"] = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
        output.parent.mkdir(parents=True, exist_ok=True)
        tmp = output.with_suffix(".part")
        tmp.write_text(json.dumps(result, ensure_ascii=False, sort_keys=True, separators=(",", ":"))+"\n")
        tmp.replace(output)
        print(f"{offset+len(batch)}/{len(names)}: {sum(map(len,found.values()))} OSM candidates", flush=True)
        if offset+len(batch) < len(names):
            time.sleep(1)


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]), set(sys.argv[3:]))
