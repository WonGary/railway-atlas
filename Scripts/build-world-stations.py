"""Export the OSM station nodes of the existing rail-first snapshot for lookup."""
import json,struct,unicodedata,sys
from pathlib import Path
raw=Path("Sources/RailwayAtlas/Resources/rail-first.bin").read_bytes()
assert raw[:8]==b"RAILV002"
offsets=struct.unpack_from("<37137I",raw,8)
start=8+37137*4
pos=start+offsets[4368]
end=start+offsets[20752]
nodes=[];seen=set()
while pos<end:
    osm,lon,lat,n=struct.unpack_from("<QiiH",raw,pos)
    pos+=18
    name=raw[pos:pos+n].decode("utf-8")
    pos+=n
    assert name and osm not in seen and abs(lat)<=850000000 and abs(lon)<=1800000000
    seen.add(osm)
    normalized="".join(c for c in unicodedata.normalize('NFKD',name).lower() if c.isalnum())
    nodes.append([name,normalized,lat,lon,osm])
assert pos==end and len(nodes)==76250
nodes.sort(key=lambda r:(r[1],r[4]))
print(len(nodes),[i for i in nodes if i[0] in ("Zürich HB","Zürich Hauptbahnhof","Berlin Hauptbahnhof (tief)","恵那","新宿")][:8])
Path(sys.argv[1]).write_text(json.dumps(nodes,ensure_ascii=False,separators=(",",":")))
