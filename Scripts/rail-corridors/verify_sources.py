"""Independently verify every displayed rail segment against dated source edges.

Use only the specified folder of public source snapshots. The script never
downloads data. Shapely is needed only for this geometric verification.
"""
import argparse, hashlib, json, math, zipfile
from collections import defaultdict
from pathlib import Path
from shapely.wkt import loads as wkt

HERE=Path(__file__).resolve().parent
read=lambda p:json.loads(p.read_bytes())
def require(ok,reason):
    if not ok:raise ValueError(reason)
def vertex(xy):
    return tuple(round(v*1e7) for v in xy[:2])
def validate(src,site):
    refs=read(HERE/'sources.json')
    ledger=read(HERE/'ways.json')
    stations=read(HERE/'stations.json')
    tracks=read(HERE/'tracks.json')
    relevant={way for segments in ledger.values() for proof in segments for way in proof['ways']}
    wanted={r['osm'] for r in stations.values()}
    positions=defaultdict(set)
    lines=defaultdict(set)
    for name,row in refs.items():
        if 'sha256' in row:
            require(hashlib.sha256((src/name).read_bytes()).hexdigest()==row['sha256'],'changed input '+name)
    for name in ['sor1','sor2','sor-node']:
        v=read(src/name)['elements'][0]
        require(all(v[k]==refs[name][k] for k in refs[name] if k!='url'),'OSM identity mismatch')
    node=refs['sor-node']
    require(refs['sor1']['nodes'][-1]==node['id']==refs['sor2']['nodes'][0],'junction not shared')
    def include(way,pts):
        if way not in relevant:return
        vertices=list(map(vertex,pts))
        if way in ['970172160','970172163']:
            j=-1 if way=='970172160' else 0
            correct=vertex((node['lon'],node['lat']))
            require(math.dist(vertices[j],correct)<=1,'junction rounding exceeded')
            vertices[j]=correct
        lines[way].update(zip(vertices,vertices[1:]))
    for name in refs:
        if name.endswith('.zip'):
            with zipfile.ZipFile(src/name) as z,z.open('railways.geojson') as f:
                for raw in f:
                    row=raw.strip().rstrip(b',')
                    if len(row)<50 or not row.startswith(b'{'):continue
                    entry=json.loads(row)
                    props=entry['properties'];oid=props['id'];g=entry['geometry']
                    if oid in wanted and g['type']=='Point':
                        positions[oid].add(vertex(g['coordinates']))
                    if props['railway']=='rail' and g['type']=='LineString':
                        include(oid.split('/')[-1],g['coordinates'])
        if name.endswith('.json'):
            for row in read(src/name):
                if row['kind']=='rail':
                    include(row['way'].split('/')[-1],list(wkt(row['g']).coords))
                elif row['kind'] in ('station','halt'):
                    oid='node/'+row['way'].split('/')[-1]
                    if oid in wanted:positions[oid].add(vertex(wkt(row['g']).coords[0]))
    require(set(lines)==relevant,'missing reference way')
    for item in stations.values():
        require(vertex(item['xy']) in positions[item['osm']],item['name']+' lacks a source position')
    print('PASS',len(positions),'station identities and',len(lines),'OSM rail ways from the six extracts and supplementary queries')
    checked=0;subdivided=0
    # Verify source end points before accepting any interpolated sample.
    # The only fractional stop explicitly allowed is the Dossor projection.
    def supports(point,a,b):
        dx=b[0]-a[0];dy=b[1]-a[1]
        if not (dx or dy):return False
        f=((point[0]-a[0])*dx+(point[1]-a[1])*dy)/(dx*dx+dy*dy)
        return 0<=f<=1 and math.hypot(point[0]-a[0]-f*dx,point[1]-a[1]-f*dy)<1.1
    for key,route in tracks.items():
        x=y=0;pts=[]
        for dy,dx in zip(route['deltas'][::2],route['deltas'][1::2]):
            x+=dx;y+=dy;pts.append((x,y))
        require(len(pts)==len(set(pts)),'loop in '+key)
        total=0
        for proof in ledger[key]:
            left=route['stops'][proof['start']];right=route['stops'][proof['end']]
            chain=pts[left:right+1]
            check_edges=defaultdict(list)
            for oid in proof['ways']:
                for a,b in lines[oid]:
                    check_edges[a].append((b,oid));check_edges[b].append((a,oid))
                    if oid=='289864638':
                        q=pts[route['stops']['DOS']]
                        if supports(q,a,b):
                            check_edges[a].append((q,oid));check_edges[b].append((q,oid))
                            check_edges[q]+=[(a,oid),(b,oid)]
            offsets={v:i for i,v in enumerate(chain)}
            # Overlapping OSM ways can share an edge. The entire recorded
            # sequence must be supported in order, including a return to
            # an earlier way after a turnout. A greedy first-ID tie break
            # would misclassify coincident segments.
            sequence=proof['ways']
            pending={0:{(-1,0)}}
            for i,first in enumerate(chain[:-1]):
                labels=pending.pop(i,())
                if not labels:continue
                hits={(offsets[b],oid) for b,oid in check_edges.get(first,[]) if offsets.get(b,-1)>i
                      and all(supports(m,first,b) for m in chain[i+1:offsets[b]])}
                for j,oid in hits:
                    for last,count in labels:
                        which=last if last>=0 and sequence[last]==oid else last+1
                        if which<len(sequence) and sequence[which]==oid:
                            pending.setdefault(j,set()).add((which,count+1))
            require((len(sequence)-1,proof['sourceEdges']) in pending.get(len(chain)-1,set()),
                    'incomplete edge/way sequence '+key+' '+proof['start']+'-'+proof['end'])
            subdivided+=len(chain)-1-proof['sourceEdges']
            total+=proof['sourceEdges']
        checked+=total
        print('PASS',key,len(pts),'points verified on',total,'segments, including long straight edges')
    print('PASS',checked,'source edges after station splitting,',subdivided,'additional samples on existing edges')
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder',type=Path)
    args=parser.parse_args()
    validate(args.folder,HERE.parents[1]/'Web/station-directory/major/corridors')
