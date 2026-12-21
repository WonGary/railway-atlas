"""Add a close-up level to an existing satellite context. Python 3.12, shapely 2, pyshp 3.
Input GeoJSON in EPSG:4326, in ascending FID order. The polygons are used ONLY
to verify the side of the line and never to move or replace an edge.
"""
from pathlib import Path
import hashlib, json, sys, zipfile, collections, math
import shapely as sh
import shapefile
from shapely.geometry import shape


folder=Path(sys.argv[1])
def read(name):
    return json.loads((folder/name).read_bytes())['features']
source=Path('Web/satellite-labels/context.json')
base=json.loads(source.read_bytes())
names={p['code']:p['name'] for p in base['labels'] if p['kind']=='country'}
# Never use a downloaded country's external claim as China's outline.
with zipfile.ZipFile(folder/'tdt2') as z:
    raw=z.read('GeoJSON/中国_省.geojson')
assert hashlib.sha256(raw).hexdigest()=='3af8294f9ad61cc2bf84c1bb7e4bbf86a6336c68d754b699a0e6ddc33ef81486'
cn={f['properties']['name']:shape(f['geometry']) for f in json.loads(raw)['features'] if f['geometry']['type']=='MultiPolygon'}
assert len(cn)==34
outline=sh.union_all(list(cn.values()))
sh.prepare(outline)
# Retain classifications from the existing verified contour dataset. Recover
# full precision by matching endpoints to actual Tianditu vertices.
def rounded(v):return tuple(round(k,4) for k in v)
links=collections.defaultdict(set)
for region in cn.values():
    for polygon in sh.get_parts(region):
        for ring in sh.get_rings(polygon):
            coords=list(ring.coords)
            for a,b in zip(coords,coords[1:]):
                if a==b:continue
                links[rounded(a),rounded(b)].add((a,b))
                links[rounded(b),rounded(a)].add((b,a))
def restore(row):
    # Match a chain, not individual rounded positions. An edge shorter than
    # 0.0001 degrees can have two identical rounded endpoints.
    points=[(x,y) for y,x in row['points']]
    found=[]
    for i,(u,v) in enumerate(zip(points,points[1:])):
        options=links[u,v]
        if not options:raise ValueError(('no source edge',u,v))
        found=([list(pair) for pair in options] if i==0 else
               [path+[b] for path in found for a,b in options if path[-1]==a and path[-2]!=b])
    if len(found)!=1:raise ValueError(('ambiguous chain',points[0],len(found)))
    return found[0]
contours=json.loads(Path('Web/data/card-contours.json').read_bytes())
chains=[]
def add(kind,coords,pair=None):
    coords=list(coords)
    if len(coords)<2:return
    # Preserve each original edge, sharing a single endpoint between blocks.
    begin=0
    for j in range(1,len(coords)):
        # Use shorter blocks for international junctions and meandering
        # rivers. A failed test shouldn't suppress all names for 20 km.
        maxn=16 if kind=='border' and not pair else 64
        extent=.075 if maxn==16 else .23
        if j==len(coords)-1 or j-begin>=maxn or math.dist(coords[begin],coords[j])>extent:
            chains.append((kind,coords[begin:j+1],pair))
            begin=j
for field,kind in [('settled','border'),('undelimited','pending'),('provinceLines','province')]:
    for row in contours[field]:
        add(kind,restore(row))
print('CN blocks',len(chains),flush=True)
edges=read('un-lines.json')
assert len(edges)==len({f['properties']['FID'] for f in edges})==320
excluded={'BTN_XXX','IND_XX1','IND_XX2','IND_XX3','IND_XX4','XXX_XX1','XXX_XX2'}
for f in edges:
    a=f['properties']; k=a['ISO3CD']
    assert 'CHN' not in k and a['BDYTYP'] in [1,2,3,4]
    if k in excluded:continue
    for geom in sh.get_parts(shape(f['geometry'])):
        assert geom.geom_type=='LineString'
        add('border' if a['BDYTYP']==1 else 'separation',geom.coords,k.split('_'))
# The Cyprus sovereign base limit is a special boundary (UN type 9).
# It is not an international border, so it gets no country pair.
limits=read('limits.json')
assert len(limits)==1 and limits[0]['properties']['BDYTYP']==9 and limits[0]['properties']['ISO3CD']=='CYP_GBR'
for geom in sh.get_parts(shape(limits[0]['geometry'])):
    add('separation',geom.coords)
# Exclusive point-in-polygon tests; multiple matches and gaps are not evidence.
class Lookup:
    def __init__(self,records):
        polys,self.keys=zip(*records)
        self.tree=sh.STRtree(polys)
    def find(self,coords):
        i,j=self.tree.query(sh.points(coords),predicate='within')
        hits=collections.Counter(i)
        out=[None]*len(coords)
        for row,col in zip(i,j):
            if hits[row]==1:out[row]=self.keys[col]
        return out
areas=read('un-areas.json')
assert len(areas)==len({f['properties']['FID'] for f in areas})==291
def pieces(geom,key):
    for p in sh.get_parts(sh.make_valid(geom) if not geom.is_valid else geom):
        if p.geom_type=='Polygon':yield p,key
def countries():
    for f in areas:
        iso=f['properties']['ISO3CD']
        if iso in names and iso!='CHN':yield from pieces(shape(f['geometry']),iso)
    yield from pieces(outline,'CHN')
un=Lookup(countries())
def admins():

    with shapefile.Reader(str(folder/'ne.zip')) as reader:
        for f in reader.iterShapeRecords():
            iso=f.record.adm0_a3;name=f.record.name_zh
            if not name or iso in ('CHN','HKG','MAC','TWN') or iso not in names:continue
            if any(n in name for n in ['阿鲁纳','阿魯納','阿鲁那','阿魯那']):continue
            yield from pieces(shape(f.shape.__geo_interface__),(iso,name))
regions=Lookup(admins())
domestic=Lookup((p,('CHN',name)) for name,poly in cn.items() for p in sh.get_parts(poly))
print('indexed',len(chains),flush=True)
# Probe three interior edges per block. The normal points left in lon/lat.
def probes(points,dist):
    pts=[]
    for f in (.16,.5,.84):
        i=int((len(points)-1)*f)
        (x,y),(a,b)=points[i:i+2]
        c=math.cos(math.radians(y));dx=(a-x)*c;dy=b-y
        r=math.hypot(dx,dy)
        if r<1e-10:return []
        for s in [1,-1]:
            pts.append(((x+a)*.5-s*dist*dy/(c*r),(y+b)*.5+s*dist*dx/r))
    return pts
def encode(points):
    out=[]
    def number(v):
        v=2*v if v>=0 else -2*v-1
        while v>=32:out.append(chr(95+(v&31)));v>>=5
        out.append(chr(v+63))
    a=b=0
    for x,y in points:
        x,y=round(x*1e6),round(y*1e6)
        number(x-a);number(y-b);a=x;b=y
    return ''.join(out)
def unanimous(values):
    return values[0] if values and all(x==values[0] for x in values) else None
def sides(i):
    kind,points,pair=chains[i]
    if kind not in ('border','province'):return None
    country=cs[i]
    admin=local[i] if kind=='province' else rs[i]
    if not country or not admin:return None
    if kind=='border' and not pair:
        # The two authorities may place a river differently. Identify the
        # Chinese side directly from Tianditu; on the opposite side require
        # the same foreign country in at least two independent transects.
        chinese=[n for n in (0,1) if all(local[i][n::2]) and not any(local[i][1-n::2])]
        if len(chinese)!=1:return None
        side=chinese[0]
        others=[k for k in country[1-side::2]+outer[i][1-side::2] if k and k!='CHN']
        if not unanimous(others) or len(others)<2:return None
        if any(k and k!='CHN' and k!=others[0] for k in country[side::2]):return None
        if not all(c==others[0] or o==others[0] for c,o in zip(country[1-side::2],outer[i][1-side::2])):return None
        country=['CHN',others[0]] if side==0 else [others[0],'CHN']
    result=[]
    for side in (0,1):
        iso=unanimous(country[side::2]);region=unanimous(admin[side::2])
        if kind=='province':
            if not region or region[0]!='CHN':return None
            result.append(region[1]);continue
        if not iso or iso not in names:return None
        if iso=='CHN':region=unanimous(local[i][side::2])
        name=names[iso]
        if region and region[0]==iso and region[1]!=name:name+='|'+region[1]
        result.append(name)
    if kind=='border':
        if pair and set(country)!=set(pair):return None
        if not pair and 'CHN' not in country:return None
        if len(set(country))!=2:return None
    return result if result[0]!=result[1] else None
def lookup(tree,dist):
    samples=[probes(p,dist if kind!='province' else .0003) for kind,p,pair in chains]
    raw=iter(tree.find(sumlists(samples)))
    return [[next(raw) for p in row] for row in samples]
def sumlists(rows):return [p for row in rows for p in row]
cs=lookup(un,.003)
outer=lookup(un,.012)
rs=lookup(regions,.008)
local=lookup(domestic,.0003)
out=[]
for i,(kind,points,pair) in enumerate(chains):
    x,y=zip(*points)
    row=dict(kind=kind,box=[min(x),min(y),max(x),max(y)],path=encode(points))
    side=sides(i)
    if side:row['sides']=side
    out.append(row)
print('coverage',collections.Counter((r['kind'],bool(r.get('sides'))) for r in out))
print('points',sum(len(p)-1 for _,p,_ in chains),'blocks',len(out))
# 5.625 degree grid, one cached file per non-empty cell. Duplicate only
# blocks touching an edge; retain IDs for exact deduplication on viewport joins.
tiles=collections.defaultdict(dict)
for i,row in enumerate(out):
    a,b,c,d=row['box']
    for x in range(math.floor((a+180)/5.625),math.floor((c+180)/5.625)+1):
        for y in range(math.floor((b+90)/5.625),math.floor((d+90)/5.625)+1):
            tiles[f'{x}-{y}'][i]=row
base.pop('detail',None)
index={}
root=source.parent/'frontiers'
root.mkdir(exist_ok=True)
for key,rows in sorted(tiles.items()):
    blob=json.dumps(rows,ensure_ascii=False,separators=(',',':'),allow_nan=False).encode()
    digest=hashlib.sha256(blob).hexdigest()
    index[key]=dict(hash=digest,bytes=len(blob))
    (root/(key+'-'+digest[:16]+'.json')).write_bytes(blob)
base['detailIndex']=index
print('tiles',len(index),'size',sum(r['bytes'] for r in index.values()),'max',max(r['bytes'] for r in index.values()))
base['edition']='2026-12-22'
encoded=json.dumps(base,ensure_ascii=False,separators=(',',':'),allow_nan=False)+'\n'
for p in [source,Path('Sources/RailwayAtlas/Resources/satellite-context.json')]:p.write_text(encoded)
print('bytes',len(encoded.encode()))
