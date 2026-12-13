"""Import a bounded QLever OSM query (?way ?n ?wkt) for gaps in the HOT extract."""
import datetime
import json
import re
import sys
from pathlib import Path

tsv, output = map(Path,sys.argv[1:3])
records=[]
lines=tsv.read_text().splitlines()
assert lines[0]=="?way\t?n\t?wkt"
for row in lines[1:]:
    ident,label,wkt=row.split("\t")
    if wkt.startswith('"'):
        wkt,suffix=wkt.rsplit('"',1)
        assert suffix in ("","^^<http://www.opengis.net/ont/geosparql#wktLiteral>")
        wkt=json.loads(wkt+'"')
    ident=re.fullmatch(r"<https://www.openstreetmap.org/way/(\d+)>",ident)
    if ident and wkt.startswith("LINESTRING(") and wkt.endswith(")"):
        records.append([int(ident[1]),json.loads(label),[list(map(float,p.split())) for p in wkt[11:-1].split(",")]])
assert records
output.write_text(json.dumps({"source":"https://qlever.dev/api/osm-planet","license":"ODbL 1.0",
    "retrievedUTC":datetime.datetime.now(datetime.timezone.utc).date().isoformat(),"ways":sorted(records)},
    separators=(",",":"),ensure_ascii=False)+"\n")
