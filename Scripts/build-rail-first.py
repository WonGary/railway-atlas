"""Compile local display-only overview lines and OSM station nodes for the native map.
Usage: python3 Scripts/build-rail-first.py stations.tsv main.tsv.gz
The TSV comes from Scripts/rail-first.rq (QLever OSM planet). Do not infer routes
or exact speeds from these generalized line bands.
"""
import hashlib,json,math,re,struct,sys,gzip,runpy
from shapely import LineString
from pathlib import Path
from collections import defaultdict
out=Path('Sources/RailwayAtlas/Resources/rail-first.bin')
bands=['unknown','below160','speed160','speed200','speed250','speed300','speed350']
blocks=defaultdict(bytearray)
size=sum(4**z for z in (2,4,6,7))+4**7
def key(z,x,y):return sum(4**v for v in (2,4,6,7) if v<z)+x*(1<<z)+y
for z in (2,4,6):
    for name in ('world','speed'):
        data=json.loads(Path(f'Web/data/rail/{name}-z{z}.json').read_bytes())
        for tile,raw in sorted(data['tiles'].items()):
            x,y=map(int,tile.split('/'))
            buf=blocks[key(z,x,y)]
            groups=raw if name=='speed' else {'unknown':raw}
            for category,paths in groups.items():
                for points in paths:
                    if len(points)<4:continue
                    assert len(points)%2==0 and len(points)//2<65536
                    buf.extend(struct.pack('<BH',bands.index(category),len(points)//2))
                    vals=[round(p*1024/data['extent']) for p in points]
                    buf.extend(struct.pack('<'+'h'*len(points),*vals))
# For city approaches, retain real OSM bends instead of stretching
# the 512-unit continental overview. Simplification tolerance is ~29 m
# at the equator, below one screen point at z10.
from collections import Counter
lib=runpy.run_path("Portable/export-world-speeds.py")
edges=lib["edges_by_tile"];trace=lib["paths"]
extent=16384
edges.__globals__["EXTENT"]=extent
bucket=defaultdict(set)
counts=Counter()
digest=hashlib.sha256()
with gzip.open(sys.argv[2],"rb") as fp:
    assert fp.readline().strip()==b"?way\t?speed\t?shape"
    for row in fp:
        digest.update(row)
        way,speed,wkt=row.decode().rstrip().split("\t")
        assert way.startswith("<https://www.openstreetmap.org/way/")
        if not wkt.startswith('"LINESTRING('): continue
        coords=[]
        for pt in wkt[12:wkt.index(")")].split(","):
            x,y=map(float,pt.split())
            if abs(y)>85 or abs(x)>=180:break
            coords.append(((x+180)/360,(1-math.asinh(math.tan(math.radians(y)))/math.pi)/2))
        else:
            if len(coords)<2:continue
            cat=lib["band"](speed) or "unknown"
            counts[cat]+=1
            if len(coords)>2:coords=LineString(coords).simplify(1.5/(128*extent),preserve_topology=False).coords
            edges(coords,7,bucket,cat)
assert sum(counts.values())>1100000 and len(counts)==7
print("OSM mainlines",dict(counts),"sha256 rows",digest.hexdigest(),flush=True)
for k in sorted(bucket):
    x,y,cat=k
    buf=blocks[20752+128*x+y]
    for path in trace(bucket.pop(k)):
        if len(path)<4:continue
        line=list(LineString(zip(path[::2],path[1::2])).simplify(1.5,preserve_topology=False).coords)
        vals=[round(n) for point in line for n in point]
        if len(vals)<4:continue
        assert len(vals)//2<65536
        buf.extend(struct.pack('<BHHHHH',bands.index(cat),len(vals)//2,min(vals[::2]),min(vals[1::2]),max(vals[::2]),max(vals[1::2])))
        buf.extend(struct.pack('<'+'H'*len(vals),*vals))
raw=Path(sys.argv[1]).read_bytes()
seen=set()
for line in sorted(raw.decode().splitlines()[1:]):
    uid,name,geom=line.split('\t')
    node=int(uid.split('/')[-1].rstrip('>'))
    x,y=map(float,geom[6:-1].split())
    if node in seen or abs(y)>85 or abs(x)>=180:continue
    name=name[1:-1].replace(r'\"','"').strip().encode()
    if not 0<len(name)<512:continue
    seen.add(node)
    col=int((x+180)/360*128)
    row=int((1-math.asinh(math.tan(math.radians(y)))/math.pi)*64)
    blocks[key(7,col,row)].extend(struct.pack('<QiiH',node,round(x*1e7),round(y*1e7),len(name))+name)
header=bytearray(b'RAILV002')
payload=bytearray()
for k in range(size+1):
    header.extend(struct.pack('<I',len(payload)))
    payload.extend(blocks.get(k,b''))
out.write_bytes(header+payload)
print('stations',len(seen),'bytes',out.stat().st_size,'raw SHA256',hashlib.sha256(raw).hexdigest(),'output',hashlib.sha256(header+payload).hexdigest())
