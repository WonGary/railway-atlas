"""Independent vertex check. Pass the source folder used by build-satellite-detail.py."""
import collections,hashlib,json,sys,zipfile
from pathlib import Path
folder=Path(sys.argv[1])
web=Path('Web/satellite-labels/context.json').read_bytes()
assert web==Path('Sources/RailwayAtlas/Resources/satellite-context.json').read_bytes()
context=json.loads(web)
def decode(s):
    xy=[0,0];axis=0;value=shift=0
    for b in s.encode('ascii'):
        b-=63
        assert 0<=b<64 and shift<35
        value+=(b%32)<<shift
        if b>=32:shift+=5;continue
        xy[axis]+=(value>>1)^-(value&1)
        axis^=1;value=shift=0
        if axis==0:yield tuple(xy)
    assert not axis and not shift
def key(xy):return tuple(round(x*1000000)for x in xy)
def edges(coords):
    points=list(map(key,coords))
    return zip(points,points[1:])
tdt=set()
raw=zipfile.ZipFile(folder/'tdt2').read('GeoJSON/中国_省.geojson')
assert hashlib.sha256(raw).hexdigest()=='3af8294f9ad61cc2bf84c1bb7e4bbf86a6336c68d754b699a0e6ddc33ef81486'
for f in json.loads(raw)['features']:
    if f['geometry']['type']=='MultiPolygon':
        for poly in f['geometry']['coordinates']:
            for ring in poly:
                for a,b in edges(ring):tdt.add((a,b));tdt.add((b,a))
# Verify every fine provincial and Chinese land segment against both the
# original vertices and the pre-existing settled/pending classification.
coarse=json.loads(Path('Web/data/card-contours.json').read_bytes())
expected=collections.Counter()
for k,name in [('settled','border'),('undelimited','pending'),('provinceLines','province')]:
    for row in coarse[k]:
        pts=[tuple(reversed(p)) for p in row['points']]
        expected.update((name,a,b) for a,b in zip(pts,pts[1:]))
def near(v):return tuple(round(x/1e6,4) for x in v)
def external():
    for f in json.loads((folder/'un-lines.json').read_bytes())['features']+json.loads((folder/'limits.json').read_bytes())['features']:
        code=f['properties']['ISO3CD']
        assert 'CHN' not in code
        if code in ('BTN_XXX','IND_XX1','IND_XX2','IND_XX3','IND_XX4','XXX_XX1','XXX_XX2'):continue
        geom=f['geometry']
        for path in ([geom['coordinates']] if geom['type']=='LineString' else geom['coordinates']):
            for a,b in edges(path):
                yield ('border' if f['properties']['BDYTYP']==1 else 'separation',a,b)
un=external()
counts=collections.Counter()
rows={}
for cell,item in context['detailIndex'].items():
    data=Path('Web/satellite-labels/frontiers',cell+'-'+item['hash'][:16]+'.json').read_bytes()
    assert len(data)==item['bytes'] and hashlib.sha256(data).hexdigest()==item['hash']
    for rowID,row in json.loads(data).items():
        assert rows.setdefault(int(rowID),row)==row
for i in range(len(rows)):
    block=rows[i]
    kind=block['kind']
    if kind in ('pending','separation'):assert 'sides' not in block
    points=list(decode(block['path']))
    assert len(points)>1
    xs,ys=zip(*points)
    assert [min(xs),min(ys),max(xs),max(ys)]==[round(x*1e6) for x in block['box']]
    for a,b in zip(points,points[1:]):
        if (a,b) in tdt and expected[kind,near(a),near(b)]:
            assert a!=b
            expected[kind,near(a),near(b)]-=1
            counts['TDT '+kind]+=1
        else:
            assert next(un)==(kind,a,b)
            counts['UN '+kind]+=1
assert not +expected and next(un,None) is None
print('Verified every source edge, its classification and bounds',dict(counts))
print('Overview',sum(len(row['points'])-1 for row in context['lines']),'detail',sum(counts.values()))
print('SHA256',hashlib.sha256(web).hexdigest())
