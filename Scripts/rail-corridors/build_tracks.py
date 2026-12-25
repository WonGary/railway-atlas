"""Rebuild reference paths from local HOT/OSM railway extracts. Never joins dangling ends."""
from collections import defaultdict
from heapq import heappop, heappush
from pathlib import Path
import argparse
import hashlib
import json
import math
import re
import zipfile

HERE = Path(__file__).resolve().parent
WEB = HERE.parents[1] / 'Web/station-directory/major'
# These control points constrain the geometry, not which stops sell tickets.
# Each direction retains the calls and dwell times printed in its own timetable.
CHAINS = {
 'steppe': ('kz uz', 'ALM SHU TRZ TLK MKT SYM ARS SAR TAS'),
 'balkhash': ('kz', 'ALM SSG AKA KAR KAS SYB ANA ASA NUR'),
 'burabay': ('kz', 'NUR AST AKK ELT MAK BUR KOK'),
 'bishkek': ('kg kz ru', 'BIS KBA KAI MER TUR TRZ TLK MKT SYM ART TMR TST ZHA SHI KYZ JOS TOR KAZ ARL SEK SHA ZHE KAN AKT ILE ORE SOR BUZ SAM SYZ KLY KUZ CHA ASE PEN BEL PAC BAS MOR RYA SKO OZH PAV'),
 'silk': ('uz', 'TAS DAS SMK KAT NAV BUK URG XIV'),
 'amudarya': ('tj uz kz', 'DUS QUM QAR BUK MSK NUK KUN BEY KUL MKA DOS ATY'),
 'minsk': ('by ru', 'MIN ORS SMO MCY MBE'),
 'vitebsk': ('by', 'MIN SML ZHO BOR KRU TAL ORS BGS VIT'),
 'gomel': ('by', 'MIN OSI BAB KRB ZHL BUD GOM'),
 'neva': ('ru', 'SPB CHU OKU UGL BOL VVO TVE KRY MOS'),
}
def distance(a,b):
    return 111195 * math.hypot((a[0]-b[0])*math.cos(math.radians((a[1]+b[1])/2)),a[1]-b[1])

def vertices(folder, cc):
    # The Russia extract is large. Stream the line-delimited GeoJSON features
    # inside its single FeatureCollection, retaining only this part of the network.
    path = folder / (cc+'.zip')
    seen=set()
    if cc=='ru':
        parts=['mos-ways','mos-south','penza','oren','oren2','sor']
        for row in (r for name in parts for r in json.loads((folder/(name+'.json')).read_bytes())):
            if row['kind']!='rail':continue
            oid = row['way'].split('/')[-1]
            if not re.fullmatch(r'\d+',oid):raise ValueError('bad way identifier')
            if not row['g'].startswith('LINESTRING('):raise ValueError('bad line')
            points=[tuple(map(float,pair.split())) for pair in row['g'][11:-1].split(',')]
            # These two QLever geometries round the same common OSM node
            # differently by 1e-7°. Use its source coordinate, never a
            # distance-based join. See sources.json for the three OSM records.
            if oid in ('970172160','970172163'):
                where=-1 if oid=='970172160' else 0
                canonical=(52.4455570,52.6349789)
                if distance(points[where],canonical)>.02:raise ValueError('OSM node 8977977554 moved')
                points[where]=canonical
            if oid in seen:continue
            seen.add(oid)
            yield oid,points
    with zipfile.ZipFile(path) as z, z.open('railways.geojson') as f:
        for line in f:
            s=line.strip().rstrip(b',')
            if len(s)<50 or not s.startswith(b'{'):continue
            it=json.loads(s)
            g=it['geometry']
            if g['type']!='LineString' or it['properties']['railway']!='rail':continue
            oid=it['properties']['id'].split('/')[-1]
            if oid in seen:continue
            p=g['coordinates']
            if cc=='ru' and not ((29<=p[0][0]<=38.6 and 53.8<p[0][1]<60.6) or
                (37<=p[0][0]<49.5 and 52.75<p[0][1]<55.76) or
                (48<=p[0][0]<56.9 and 50.74<p[0][1]<53.8)):continue
            yield oid,p

def network(folder,countries):
    graph=defaultdict(dict)
    for cc in countries:
        for way,points in vertices(folder,cc):
            last=None
            for point in points:
                xy=tuple(point[:2])
                if last is not None and last!=xy:
                    d=distance(last,xy)
                    # Only vertices shared at their source precision are connected.
                    # No rounding, intersection inference, or repairs across borders.
                    graph[last][xy]=graph[xy][last]=(d,way)
                last=xy
    if not graph:raise ValueError('empty graph')
    return graph

def split_near_station(graph, point, source_way):
    # A surveyed stop can be on a long, straight edge with no intermediate
    # vertex. Project to that edge only, without changing its geometry.
    candidates=[]
    x,y=point
    scale=math.cos(math.radians(y))
    for a,neighbours in graph.items():
        if abs(a[0]-x)>.1 or abs(a[1]-y)>.1:continue
        for b,(_,way) in neighbours.items():
            if way!=source_way or a>=b:continue
            dx=(b[0]-a[0])*scale;dy=b[1]-a[1]
            f=((x-a[0])*scale*dx+(y-a[1])*dy)/(dx**2+dy**2)
            if not 0<f<1:continue
            q=(a[0]+f*(b[0]-a[0]),a[1]+f*(b[1]-a[1]))
            if distance(q,point)<50:candidates.append((a,b,q))
    if len(candidates)!=1:raise ValueError('ambiguous stop projection')
    a,b,q=candidates[0]
    if q in graph:raise ValueError('projected point unexpectedly intersects another way')
    del graph[a][b],graph[b][a]
    for u in (a,b):graph[u][q]=graph[q][u]=(distance(u,q),source_way)

def nearby(graph, stations):
    grid=defaultdict(list)
    for v in graph:grid[math.floor(v[0]*100),math.floor(v[1]*100)].append(v)
    out={}
    for code,station in stations.items():
        p=station['xy'];x,y=[math.floor(i*100) for i in p]
        out[code]={v:distance(p,v) for i in range(x-1,x+2) for j in range(y-1,y+2)
                   for v in grid.get((i,j),()) if distance(p,v)<=250}
    return out

def turn(a,b,c):
    cos=math.cos(math.radians(b[1]))
    ux,uy=(b[0]-a[0])*cos,b[1]-a[1]
    vx,vy=(c[0]-b[0])*cos,c[1]-b[1]
    return (ux*vx+uy*vy)/(math.hypot(ux,uy)*math.hypot(vx,vy))

def trace(graph,near,chain):
    """Shortest continuous walk via all control points, with an incoming-edge state.

    A station has several platforms. Preserve arrival direction when advancing to
    the next control point so that a dead-end siding cannot serve as a shortcut.
    The objective penalizes large offsets from the OSM station and sharp bends.
    """
    starts={(None,v):(8*d,[]) for v,d in near[chain[0]].items()}
    for a,b in zip(chain,chain[1:]):
        if not near[b] or not starts:raise ValueError('unmapped stop '+b)
        q=[];best={};prev={};count=0
        for edge,(cost,_) in starts.items():
            best[edge]=cost
            heappush(q,(cost,count,edge));count+=1
        finish=math.inf
        labels={}
        while q:
            cost,_,state=heappop(q)
            if cost!=best[state]:continue
            if cost>finish+3000:break
            u,v=state
            if v in near[b]:
                rank=cost+8*near[b][v]
                labels[state]=rank
                finish=min(finish,rank)
            for w,(length,_) in graph[v].items():
                if w==u:continue
                cosine=turn(u,v,w) if u else 1
                if cosine<0.42:continue
                value=cost+length+80*max(0,1-cosine)
                k=v,w
                if value>=best.get(k,math.inf):continue
                best[k]=value;prev[k]=state
                heappush(q,(value,count,k));count+=1
        if not labels:raise ValueError('no connected track '+a+' → '+b)
        new={}
        for state,cost in labels.items():
            path=[state[1]];v=state
            while v in prev:
                v=prev[v];path.append(v[1])
            new[state]=(cost,starts[v][1]+[list(reversed(path))])
        starts=new
    return min(starts.values(),key=lambda x:x[0])[1]

def encoded(line):
    # Only subdivide edges that already exist in one named OSM way.
    # This respects the player's <2 km sample interval on long straight tracks.
    points=[]
    for a,b in zip(line,line[1:]):
        n=max(1,math.ceil(distance(a,b)/1400))
        for j in range(n):
            points.append([round((a[i]+(b[i]-a[i])*j/n)*1e7) for i in (1,0)])
    points.append([round(line[-1][i]*1e7) for i in (1,0)])
    return points

def build(graph,near,tag,chain):
    # The two approaches meet at the Qumqoʻrgʻon station stop. End each
    # search there, requiring a shared vertex. The approach tracks do not
    # establish an operational reversal or any non-public timing.
    if tag=='amudarya':
        pivot=chain.index('QUM')
        pieces=trace(graph,near,chain[:pivot+1])+trace(graph,near,chain[pivot:])
    else:
        pieces=trace(graph,near,chain)
    full=[pieces[0][0]]+[v for seg in pieces for v in seg[1:]]
    if any(v not in graph[u] for u,v in zip(full,full[1:])):raise ValueError('gap')
    if len(set(full))!=len(full):raise ValueError('backtracking '+tag)
    allowed_turn=pieces[pivot][0] if tag=='amudarya' else None
    if any(turn(a,b,c)<0.42 and b!=allowed_turn for a,b,c in zip(full,full[1:],full[2:])):
        raise ValueError('sharp reversal')
    points=[];index={};proof=[]
    for a,b,line in zip(chain,chain[1:],pieces):
        if line[0] not in near[a] or line[-1] not in near[b] or len(line)<2:raise ValueError('station identity')
        values=encoded(line)
        if points and points[-1]!=values[0]:raise ValueError('station gap')
        if not points:points.append(values[0])
        index[a]=len(points)-1
        points.extend(values[1:])
        index[b]=len(points)-1
        links=[graph[u][v] for u,v in zip(line,line[1:])]
        ways=[w for i,(_,w) in enumerate(links) if not i or links[i-1][1]!=w]
        proof.append(dict(start=a,end=b,ways=ways,metres=round(sum(x[0] for x in links)),
                          maxInputMetres=round(max(x[0] for x in links)),sourceEdges=len(links),
                          offsetMetres=[round(near[a][line[0]],1),round(near[b][line[-1]],1)]))
    flat=[];y=x=0
    for lat,lon in points:
        flat.extend([lat-y,lon-x]);y=lat;x=lon
    title=' '.join(chain)
    print(tag,title,len(points),'points',round(sum(p['metres'] for p in proof)/1000,1),'km',
          'max offset',max(max(p['offsetMetres']) for p in proof),'m',flush=True)
    return dict(stops=index,deltas=flat),proof

def run(folder,stations,out):
    inputs=json.loads((HERE/'sources.json').read_bytes())
    for name,row in inputs.items():
        if 'sha256' not in row:continue
        if hashlib.sha256((folder/name).read_bytes()).hexdigest()!=row['sha256']:
            raise ValueError('input does not match the recorded snapshot: '+name)
    if inputs['sor1']['nodes'][-1]!=inputs['sor-node']['id'] or inputs['sor2']['nodes'][0]!=inputs['sor-node']['id']:
        raise ValueError('source metadata does not support a common OSM node')
    out.mkdir(exist_ok=True,parents=True)
    paths={};ledger={}
    for countries in [['kz','uz','kg','tj'],['by','ru'],['kg','kz','ru']]:
        graph=network(folder,countries)
        if 'tj' in countries:split_near_station(graph,stations['DOS']['xy'],'289864638')
        near=nearby(graph,stations)
        for tag,(allowed,s) in CHAINS.items():
            if not set(allowed.split()).issubset(countries) or tag in paths:continue
            paths[tag],ledger[tag]=build(graph,near,tag,s.split())
        del graph,near
    if set(paths)!=set(CHAINS):raise ValueError('track list incomplete')
    for name,obj in [('tracks',paths),('ways',ledger)]:
        (out/(name+'.json')).write_text(json.dumps(obj,separators=(',',':'),ensure_ascii=False)+'\n')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder',type=Path)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--stations',type=Path,default=HERE/'stations.json')
    args=parser.parse_args()
    run(args.folder,json.loads(args.stations.read_text()),args.out)
