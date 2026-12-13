"""Build offline full-line overviews. No network access. Requires scipy.spatial.

Arguments: station-directory  data/rail/detail  output-directory  [title ...]
The source cells contain complete, projected OSM ways (Portable/build-detail-rail.py).
Only travel along recorded tracks. Never substitute a chord between stations.
"""
import collections
import functools
import hashlib
import heapq
import json
import math
import re
import sys
from pathlib import Path
from scipy.spatial import cKDTree

HERE = Path(__file__).parent / "line-overview-inputs"
E = 262144
WORLD = 128 * E
def read(file):
    return json.loads(file.read_bytes())

def write(file, data):
    file.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":"))+"\n")

def xy(p):
    lat, lon = p
    return ((lon+180)/360*WORLD, (1-math.asinh(math.tan(math.radians(lat)))/math.pi)*WORLD/2)

def ll(p):
    x, y = p
    return [math.degrees(math.atan(math.sinh(math.pi*(1-2*y/WORLD)))), x*360/WORLD-180]

def metres(a, b):
    return 111195*math.hypot(a[0]-b[0], (a[1]-b[1])*math.cos(math.radians((a[0]+b[0])/2)))

def segment_distance(p,a,b):
    scale=math.cos(math.radians(p[0]))
    x,y=(a[1]-p[1])*scale,a[0]-p[0]
    dx,dy=(b[1]-a[1])*scale,b[0]-a[0]
    norm=dx*dx+dy*dy
    t=min(1,max(0,-(x*dx+y*dy)/norm)) if norm else 0
    return 111195*math.hypot(x+t*dx,y+t*dy)

def station_overlap(left,right,pin):
    if not pin: return None
    limit=min(1800,metres(left[-1],right[0])+300)
    def samples(path):
        result=[(0,1,path[0])]; offset=0
        for j,(a,b) in enumerate(zip(path,path[1:]),1):
            size=metres(a,b)
            if size<.01: continue
            traversed=min(size,limit-offset)
            count=math.ceil(traversed/32)
            for k in range(1,count+1):
                f=traversed*k/count/size
                q=[u+(v-u)*f for u,v in zip(a,b)]
                if metres(q,pin)<=1500: result.append((offset+f*size,j,q))
            offset+=size
            if offset>=limit: break
        return result
    rev=left[::-1]; aa=samples(rev); bb=samples(right)
    best=None
    for a in aa:
        for b in bb:
            gap=metres(a[2],b[2])
            if gap>118: continue
            candidate=(a[0]+b[0]+4*gap,a,b)
            if not best or candidate[0]<best[0]: best=candidate
    if not best: return None
    def trim(path,sample):
        _,j,p=sample
        tail=path[j:]
        return [p]+(tail[1:] if tail and tail[0]==p else tail)
    l,r=trim(rev,best[1])[::-1],trim(right,best[2])
    return (l,r) if len(l)>=2 and len(r)>=2 else None

def deltas(text):
    v = shift = 0
    for c in text:
        d = ord(c)-63
        v |= (d & 31) << shift
        if d < 32:
            yield (v >> 1) ^ -(v & 1)
            v = shift = 0
        else:
            shift += 5
    if shift:
        raise ValueError("Truncated geometry")

def pairs(encoded, x, y):
    it = iter(deltas(encoded))
    for dx in it:
        x += dx; y += next(it)
        yield (x,y)

def encode(points):
    chars, prev = [], [0,0]
    for lat, lon in points:
        for i, v in enumerate((round(lon*1e5),round(lat*1e5))):
            d = v-prev[i]; prev[i]=v
            n=(d<<1)^(d>>31)
            while n>=32:
                chars.append(chr(95+(n&31))); n>>=5
            chars.append(chr(63+n))
    return "".join(chars)

def simplify(points, tol):  # Douglas–Peucker; always keeps the ends of each station interval.
    keep={0,len(points)-1}; stack=[(0,len(points)-1)]
    while stack:
        i,j=stack.pop()
        a,b=points[i],points[j]; dx,dy=b[0]-a[0],b[1]-a[1]; norm=dx*dx+dy*dy
        far=tol*tol; at=None
        for k in range(i+1,j):
            x,y=points[k][0]-a[0],points[k][1]-a[1]
            t=min(1,max(0,(x*dx+y*dy)/norm)) if norm else 0
            d=(x-t*dx)**2+(y-t*dy)**2
            if d>far: far,at=d,k
        if at is not None:
            keep.add(at); stack.extend(((i,at),(at,j)))
        elif math.dist(a,b)>14000 and j>i+1:  # retain real vertices on long straights
            at=(i+j)//2; keep.add(at); stack.extend(((i,at),(at,j)))
    return [points[i] for i in sorted(keep)]

def key(s):
    return re.sub(r"(?:铁路|线)$","",re.sub(r"(上行|下行)线?$","",s))

class Tracks:
    def __init__(self, root):
        manifest=read(root/"index.json")
        assert (manifest["zoom"],manifest["extent"])==(7,E)
        self.date=manifest["geometryDate"]
        self.by_name=collections.defaultdict(list)
        self.anon=collections.defaultdict(list)
        self.local=collections.defaultdict(list)
        self.labels=collections.defaultdict(set)
        self.extra=collections.defaultdict(list)
        supplements=[HERE/"osm-ways.json", *sorted((HERE/"named-way-surveys").glob("*.json"))]
        for source in supplements:
            survey=read(source)
            if survey["license"]!="ODbL 1.0": raise ValueError(f"Missing OSM attribution: {source.name}")
            for _,label,points in survey["ways"]:
                self.extra[key(label)].append([tuple(round(v) for v in xy([lat,lon])) for lon,lat in points])
        seen=set()
        for cell,file in sorted(manifest["cells"].items()):
            cx,cy=map(int,cell.split("/")); ox,oy=cx*E,cy*E
            rows=read(root/file)
            for ident,label,_,usage,service,x0,y0,x1,y1,text in rows:
                if service or usage in ("industrial","military","tourism"):
                    continue
                identity=(ident,x0+ox,y0+oy,x1+ox,y1+oy)
                self.local[cx,cy].append((identity,ox,oy,text))
                if identity in seen: continue
                seen.add(identity)
                if label:
                    for name in set(key(n) for n in re.split("[;/；、]",label) if n):
                        self.by_name[name].append((ox,oy,text))
                        self.labels[name].add(label)
                else:
                    path=list(pairs(text,ox,oy))
                    if len(path)<2: continue
                    # Unnamed through-tracks are only traversable from an actual shared vertex.
                    entry=(identity,ox,oy,text)
                    for p in {path[0],path[-1]}: self.anon[p].append(entry)

    def graph(self, names):
        adj=collections.defaultdict(dict)
        def add(path):
            for a,b in zip(path,path[1:]):
                if a==b: continue
                prev=a
                count=max(1,math.ceil(math.dist(a,b)/140))
                for i in range(1,count+1):
                    p=b if i==count else tuple(round(u+(v-u)*i/count) for u,v in zip(a,b))
                    cost=math.dist(prev,p)
                    if cost: adj[prev][p]=adj[p][prev]=cost
                    prev=p
        for n in sorted(names):
            for ox,oy,text in self.by_name.get(n,()):
                add(list(pairs(text,ox,oy)))
            for path in self.extra.get(n,()): add(path)
        # Connect short station throats. No jumping across nearby track, and
        # never follow an unnamed branch indefinitely.
        seen=set(); front=[(p,0) for p in adj.keys() if p in self.anon]
        for p,cost in front:
            for ident,ox,oy,text in self.anon[p]:
                if ident in seen: continue
                path=list(pairs(text,ox,oy))
                length=sum(math.dist(a,b) for a,b in zip(path,path[1:]))
                if cost+length>3000: continue
                seen.add(ident); add(path)
                front.append((path[-1] if path[0]==p else path[0],cost+length))
        return Graph(adj)

    def station_ways(self,a,b):
        x,y=xy(a); u,v=xy(b)
        pad=1400/(40030230/WORLD*math.cos(math.radians(a[0])))
        lo,hi=min(x,u)-pad,max(x,u)+pad; low,high=min(y,v)-pad,max(y,v)+pad
        seen=set()
        for cx in range(int(lo//E),int(hi//E)+1):
            for cy in range(int(low//E),int(high//E)+1):
                for ident,ox,oy,s in self.local[cx,cy]:
                    if ident in seen: continue
                    seen.add(ident)
                    _,x0,y0,x1,y1=ident
                    if x1<lo or x0>hi or y1<low or y0>high: continue
                    part=[]
                    for q in pairs(s,ox,oy):
                        if not (lo<=q[0]<=hi and low<=q[1]<=high):
                            if len(part)>1: yield part
                            part=[]; continue
                        if not part or q!=part[-1]: part.append(q)
                    if len(part)>1: yield part

    def station_graph(self,a,b):
        adj=collections.defaultdict(dict)
        for way in self.station_ways(a,b):
            for p,q in zip(way,way[1:]): adj[p][q]=adj[q][p]=math.dist(p,q)
        return Graph(adj)

    def same_way(self,left,right):
        a,b=xy(left),xy(right); scale=40030230/WORLD*math.cos(math.radians(left[0]))
        limit=118/scale; gap=math.dist(a,b); best=None
        def projection(p,way):
            hit=None
            for i,(u,v) in enumerate(zip(way,way[1:])):
                x,y=v[0]-u[0],v[1]-u[1]; n=x*x+y*y
                if not n: continue
                t=min(1,max(0,((p[0]-u[0])*x+(p[1]-u[1])*y)/n))
                q=(u[0]+t*x,u[1]+t*y); d=math.dist(p,q)
                if d<=limit and (not hit or d<hit[0]): hit=(d,i+t,q)
            return hit
        for way in self.station_ways(left,right):
            h=projection(a,way); k=projection(b,way)
            if not h or not k or h[1]==k[1]: continue
            first,last=sorted((h,k),key=lambda value:value[1])
            piece=[first[2]]+way[math.floor(first[1])+1:math.ceil(last[1])]+[last[2]]
            if h[1]>k[1]: piece.reverse()
            length=sum(math.dist(p,q) for p,q in zip(piece,piece[1:]))
            if not gap*.4<=length<=gap*1.8+240/scale: continue
            score=h[0]+k[0]+abs(length-gap)
            if not best or score<best[0]: best=(score,piece)
        return encode([ll(p) for p in best[1]]) if best else None

class Graph:
    def __init__(self, adj):
        self.adj=adj
        self.points=list(adj)
        self.tree=cKDTree(self.points) if adj else None

    def near(self, p):
        if not self.tree: return []
        ds,ix=self.tree.query(xy(p),k=list(range(1,min(12,len(self.points))+1)))
        scale=40030230/WORLD*math.cos(math.radians(p[0]))
        return [(self.points[i],float(d)) for d,i in zip(ds,ix) if d*scale<1400 and (d-ds[0])*scale<220]

    def route(self, a, b, target_km, station=False):
        starts=self.near(a); ends=dict(self.near(b))
        if not starts or not ends: return None
        if station:
            # At a station the desired endpoints are measured track vertices, not station centroids.
            starts=[(p,d) for p,d in starts if d<=starts[0][1]+8]
            limit=min(ends.values())+8
            ends={p:d for p,d in ends.items() if d<=limit}
        scale=40030230/WORLD*math.cos(math.radians((a[0]+b[0])/2))
        straight=metres(a,b)
        budget=(max(3500,straight*1.85+2000) if not target_km else target_km*1000*1.27+3000)/scale
        # A station centre can lie between parallel platforms. Charge the
        # offsets for selecting an anchor, but never draw those offsets.
        dist={p:v*2 for p,v in starts}; prev={p:None for p in dist}
        queue=[(v,p) for p,v in dist.items()]; heapq.heapify(queue)
        finish=None; best=budget
        while queue:
            d,p=heapq.heappop(queue)
            if d>best: break
            if d!=dist[p]: continue
            if p in ends and d+2*ends[p]<best: finish,best=p,d+2*ends[p]
            for q,c in self.adj[p].items():
                v=d+c
                if v<best and v<dist.get(q,float("inf")):
                    prev[q]=p; dist[q]=v; heapq.heappush(queue,(v,q))
        if finish is None: return None
        path=[]
        while finish is not None: path.append(finish); finish=prev[finish]
        if len(path)<2: return None
        length=sum(math.dist(p,q)*scale for p,q in zip(path,path[1:]))/1000
        if target_km and abs(length-target_km)>max(3.0,target_km*.26): return None
        return encode([ll(p) for p in simplify(path[::-1],22/scale)])

def choose_pins(stops, choices, graph):
    result=[None]*len(stops)
    for i,(name,_) in enumerate(stops):
        candidates=choices.get(name,[])
        if len(candidates)==1: result[i]=candidates[0]
    for i,(name,_) in enumerate(stops):
        # Adjacent known stations disambiguate names, including a directory
        # coordinate belonging to another city. Never average candidate pins.
        neighbours=[next((p for p in seq if p),None) for seq in (result[:i][::-1],result[i+1:])]
        choices_i=choices.get(name,[])
        scored=[]
        for p in choices_i:
            nearby=graph.near(p)
            ds=[metres(p,q) for q in neighbours if q]
            score=sum(ds)/max(1,len(ds))
            if nearby: score+=nearby[0][1]
            elif graph.tree: score+=100000
            scored.append((score,p))
        scored.sort(key=lambda row:row[0])
        if not scored: continue
        best,p=scored[0]
        if len(scored)>1 and not any(neighbours) and not graph.near(p): continue
        if any(s-best<1800 and metres(p,q)>1400 for s,q in scored[1:]): result[i]=None; continue
        if any(neighbours) and all(metres(p,q)>240000 for q in neighbours if q) and not graph.near(p):
            result[i]=None; continue
        result[i]=p
    return result

def train_shapes(directory,national,only):
    """Index the bundled edition once at build time, not on every map selection."""
    meta=read(directory/"paths/index.json")
    if meta["edition"]!=national["edition"]: raise ValueError("Train shapes and station directory differ in edition")
    day=meta["edition"].replace("-","")
    calendars={i for i,days in enumerate(meta["calendars"]) if day in days}
    at=collections.defaultdict(set)
    for t,stops in national["lines"]:
        for n,_ in stops: at[n].add(t)
    result=collections.defaultdict(set)
    for filename in sorted(set(meta["groups"].values())):
        bucket=read(directory/"paths"/filename)
        for rows in bucket["trains"].values():
            for row in rows:
                if row["c"] not in calendars: continue
                calls=row["s"]
                for j,k in enumerate(row["p"]):
                    if k<0: continue
                    a=meta["names"][calls[j][0]]; b=meta["names"][calls[j+1][0]]
                    if a==b: continue
                    choices=at[a] & at[b]
                    if len(choices)!=1: continue
                    t=next(iter(choices))
                    if only and t not in only: continue
                    result[t].add((a,b,bucket["paths"][k]))
    return result

def verified_relation_edges(table, title, edition, names, kms, pins):
    """Use an audited chain for one station occurrence. Never make the other line an alias."""
    for item in table.get(title, ()):
        if item["edition"] != edition:
            continue  # Recheck the station order and distances for a new directory edition.
        i = item["slot"]
        if i < 0 or i+1 >= len(names) or names[i:i+2] != item["stops"]:
            raise ValueError(f"Relation section occurrence changed: {title} {i}")
        ds = kms[i:i+2]
        if None in ds or ds[1]-ds[0] != item["km"] or item["km"] <= 0:
            raise ValueError(f"Relation section mileage changed: {title} {i}")
        nodes = item["nodes"]
        pts = [(lat, lon) for _,lat,lon in nodes]
        runs = item["ways"]
        if (len(pts)<2 or len(set(item["relations"]))<2 or not runs or runs[0][2]!=0 or
            runs[-1][3]!=len(pts)-1 or any(a[3]!=b[2] for a,b in zip(runs,runs[1:])) or
            any(w<=0 or v<=0 or not 0<=s<e<len(pts) for w,v,s,e in runs) or
            any(not (-85<=p[0]<=85 and -180<=p[1]<=180) for p in pts)):
            raise ValueError(f"Invalid relation section chain: {title} {i}")
        lengths=[metres(a,b) for a,b in zip(pts,pts[1:])]
        if (not all(pins[i:i+2]) or metres(pts[0],pins[i])>120 or metres(pts[-1],pins[i+1])>120 or
            min(lengths)<=0 or max(lengths)>2000 or abs(sum(lengths)-item["km"]*1000)>max(500,item["km"]*100)):
            raise ValueError(f"Relation section geometry disagrees with directory: {title} {i}")
        yield i,i+1,encode(pts)

def build(directory, cells, output, only, use_lookup=True):
    from line_station_sources import candidates
    from scoped_overview_tracks import Completer
    from shared_track_sections import SharedSections
    from types import SimpleNamespace
    national=json.loads((directory/"national.js").read_text().split(" = ",1)[1].rstrip(";\n "))
    core=SimpleNamespace(HERE=HERE,E=E,WORLD=WORLD,read=read,key=key,xy=xy,ll=ll,metres=metres,
                         pairs=pairs,encode=encode,simplify=simplify)
    scoped=Completer(core,cells,national)
    shared=SharedSections(core,cells,national)
    profiles=read(HERE/"corridors.json")
    relations=read(HERE/"relation-sections.json")
    if relations["license"]!="ODbL-1.0": raise ValueError("Missing relation section attribution")
    lookup=read(HERE/"station-matches.json") if use_lookup else {}
    survey_sources=candidates(extra=True) if use_lookup else []
    if lookup and lookup["edition"] != national["edition"]:
        raise ValueError("Station evidence belongs to another directory edition")
    survey=read(HERE/"osm-stations.json")["nodes"]
    choices=collections.defaultdict(list)
    for p in read(directory/"map-points.json"):
        choices[p["name"]].append([p["coordinate"]["latitude"],p["coordinate"]["longitude"]])
    for n, rows in survey.items():
        for _,lat,lon,_ in rows:
            if not any(metres([lat,lon],p)<80 for p in choices[n]): choices[n].append([lat,lon])
    for n,s in profiles["stations"].items(): choices[n].append(s["point"])
    for n,alias in profiles["stationNames"].items(): choices[n]+=choices[alias]
    legacy=read(directory/"lines/index.json")
    reusable=read(directory/"sections/index.json")["files"]
    @functools.lru_cache(maxsize=64)
    def data(file): return read(directory/file)
    dated=train_shapes(directory,national,only)
    tracks=Tracks(cells)
    print(f"Loaded OSM ways for {len(tracks.by_name)} distinct track names.",flush=True)
    buckets=[{} for _ in range(32)]; aliases=collections.defaultdict(set)
    for title,stops in national["lines"]:
        if only and title not in only: continue
        names=[s[0] for s in stops]; kms=[s[1] for s in stops]
        keys={key(n) for n in [title,*profiles["trackNames"].get(title,[])]}
        graph=tracks.graph(keys); pins=choose_pins(stops,choices,graph)
        evidence={}
        supplement=lookup.get("lines",{}).get(title)
        if supplement:
            if hashlib.sha256("\n".join(names).encode()).hexdigest()!=supplement["order"]:
                raise ValueError(f"Station sequence changed: {title}")
            for raw,item in supplement["items"].items():
                i=int(raw)
                if not 0<=i<len(names) or names[i]!=item["name"]: raise ValueError(f"Invalid occurrence: {title} {raw}")
                if pins[i] is None:
                    pins[i]=item["p"]
                    evidence[raw]=[item["ref"],item["match"],item["state"]]
        for k in keys:
            for raw in tracks.labels.get(k,()):
                if not re.search("[;/；、]",raw): aliases[raw].add(title)
        edges=[]; covered=set()
        def offer(a,b,shape):
            if a<0 or b<=a or b>=len(names) or all(i in covered for i in range(a,b)): return
            edges.append([a,b,shape]); covered.update(range(a,b))
        # Physical sections and dated sections bind endpoints by occurrence.
        where={n:i for i,n in enumerate(names) if names.count(n)==1}
        existing=[]
        if title in legacy:
            existing.extend((where[a],where[b],s) for a,b,s in data("lines/"+legacy[title])[title]
                            if a in where and b in where)
        if title in reusable:
            bundle=data("sections/"+reusable[title])[title]
            if bundle["nodes"]==names: existing.extend(bundle["edges"])
        def add_existing(row):
            a,b,s=row
            if a==b or min(a,b)<0 or max(a,b)>=len(names): return
            shape=[[y/1e5,x/1e5] for x,y in pairs(s,0,0)]
            if len(shape)<2 or any(metres(p,q)>32000 for p,q in zip(shape,shape[1:])): return
            if b<a: a,b=b,a; shape.reverse()
            if pins[a] and metres(shape[0],pins[a])>1600 or pins[b] and metres(shape[-1],pins[b])>1600: return
            # A long section must actually pass every known intermediate stop in order.
            cursor=0
            for pin in (p for p in pins[a+1:b] if p is not None):
                cursor=next((j for j in range(cursor,len(shape)-1) if segment_distance(pin,shape[j],shape[j+1])<=1600),-1)
                if cursor<0: return
            offer(a,b,encode(shape))
        for row in sorted(existing,key=lambda e:abs(e[0]-e[1])):
            if abs(row[0]-row[1])==1: add_existing(row)
        for a,b,s in verified_relation_edges(relations["lines"],title,national["edition"],names,kms,pins):
            offer(a,b,s)
        cumulative=len(kms)>1 and all(k is not None for k in kms) and all(b>=a for a,b in zip(kms,kms[1:]))
        anchors=[i for i,p in enumerate(pins) if p]
        for a,b in zip(anchors,anchors[1:]):
            if all(i in covered for i in range(a,b)): continue
            target=kms[b]-kms[a] if cumulative else None
            shape=graph.route(pins[a],pins[b],target)
            if shape: offer(a,b,shape)
        for row in sorted(existing,key=lambda e:abs(e[0]-e[1])): add_existing(row)
        # Pre-resolve the same fallback as the runtime. Only a unique physical
        # line, matching endpoints, ordered stops and measured mileage qualify.
        dated_rows=sorted(((where[a],where[b],s) for a,b,s in dated.get(title,()) if a in where and b in where),
                          key=lambda row:(abs(row[0]-row[1]),row))
        train_sections=0
        for a,b,s in dated_rows:
            if not pins[a] or not pins[b] or kms[a] is None or kms[b] is None: continue
            if all(i in covered for i in range(min(a,b),max(a,b))): continue
            shape=[[y/1e5,x/1e5] for x,y in pairs(s,0,0)]
            if len(shape)<2 or metres(pins[a],shape[0])>1400 or metres(pins[b],shape[-1])>1400: continue
            length=sum(metres(p,q) for p,q in zip(shape,shape[1:])); expected=abs(kms[b]-kms[a])*1000
            if expected<=0 or abs(length-expected)>max(2500,expected*.18): continue
            before=len(covered); add_existing((a,b,s))
            train_sections+=len(covered)-before
        # Independent tracks can stop at opposite ends of a large station. Keep
        # the pieces separate and connect them only along a recorded track.
        ends=collections.defaultdict(lambda: [[],[]])
        @functools.lru_cache(maxsize=256)
        def geometry(s): return [[y/1e5,x/1e5] for x,y in pairs(s,0,0)]
        incoming=collections.defaultdict(list); outgoing=collections.defaultdict(list)
        for j,(a,b,s) in enumerate(edges): incoming[b].append(j); outgoing[a].append(j)
        for i in sorted(incoming.keys() & outgoing.keys()):
            if len(incoming[i])!=1 or len(outgoing[i])!=1: continue
            l,r=incoming[i][0],outgoing[i][0]; left=geometry(edges[l][2]); right=geometry(edges[r][2])
            if metres(left[-1],right[0])<=120: continue
            cut=station_overlap(left,right,pins[i])
            if cut: edges[l][2],edges[r][2]=map(encode,cut)
        for a,b,s in edges:
            p=geometry(s)
            ends[a][1].append(p[0]); ends[b][0].append(p[-1])
        joins=[]; gaps=[]
        for i,(left,right) in sorted(ends.items()):
            if not left or not right: continue
            gap,l,r=min((metres(l,r),l,r) for l in left for r in right)
            if gap<=120: continue
            # Also look inside longer verified shapes that pass through the station.
            link=None
            for ia,ib,s in existing:
                if not min(ia,ib)<i<max(ia,ib): continue
                p=geometry(s)
                if len(p)<2: continue
                u=min(range(len(p)),key=lambda k:metres(l,p[k]))
                v=min(range(len(p)),key=lambda k:metres(r,p[k]))
                if u==v or metres(l,p[u])>120 or metres(r,p[v])>120: continue
                segment=p[u:v+1] if u<v else p[v:u+1][::-1]
                if sum(metres(x,y) for x,y in zip(segment,segment[1:]))>gap*1.8+240: continue
                link=encode(segment); break
            if not link and gap<3500:
                link=tracks.same_way(l,r)
            if not link and gap<3500:
                for variant in (0,1,2):
                    g=tracks.station_graph(l,r) if variant==2 else graph
                    s=g.route(l,r,None,station=variant!=0)
                    if s:
                        p=geometry(s)
                        if metres(p[0],l)<=120 and metres(p[-1],r)<=120 and sum(metres(x,y) for x,y in zip(p,p[1:]))<=gap*1.8+240:
                            link=s; break
            if link: joins.append([i,link])
            else: gaps.append(i)
        slot=hashlib.sha256(title.encode()).digest()[0]%len(buckets)
        buckets[slot][title]={"names":names,"pins":[[round(x,6) for x in p] if p else None for p in pins],
                              "edges":sorted(edges),"joins":joins,"gaps":gaps,"trainSections":train_sections}
        if evidence: buckets[slot][title]["stationSources"]=evidence
        if use_lookup:
            # A different city in yesterday's search must not permanently
            # disable today's lookup. Ship the rejected evidence with the hole.
            ask=[i for i in range(len(names)) if pins[i] is None]
            if ask:
                out=buckets[slot][title]; out["lookupMissing"]=ask
                held={}
                for i in ask:
                    seen={(r["ref"],tuple(r["p"])) for table in survey_sources for r in table.get(names[i],())}
                    if seen: held[i]=[{"ref":ref,"p":list(p)} for ref,p in sorted(seen)]
                if held: out["lookupHeld"]=held
                km=lookup.get("lookupKilometres",{}).get(title)
                if km is not None: out["lookupKilometres"]=km
        additions=scoped.extend(title,stops,buckets[slot][title])
        for entry in additions: covered.add(entry["slot"])
        borrowed,_=shared.extend(title,stops,buckets[slot][title])
        covered.update(map(int,borrowed))
        gaps=buckets[slot][title]["gaps"]
        aliases[title].add(title)
        if only or title in ("富西线","陇海线"):
            print(title,len(anchors),"/",len(names),"pins;",len(covered),"/",len(names)-1,
                  "sections; missing:",[names[i:i+2] for i in range(len(names)-1) if i not in covered],
                  "station joins missing:",[names[i] for i in gaps],flush=True)
    output.mkdir(parents=True,exist_ok=True)
    files={}
    for i,bucket in enumerate(buckets):
        name=f"{i:02}.json"; write(output/name,bucket)
        for title in bucket: files[title]=name
    titles=set(files)
    for raw,ts in aliases.items():
        if len(ts)==1 and raw not in titles: files[raw]=next(iter(ts))
    physical=read(directory/"lines/physical-lines.json")
    for raw,row in physical.items():
        if row["title"] in titles and raw not in titles: files[raw]=row["title"]
    write(output/"index.json",{"schema":1,"edition":national["edition"],"trainDay":national["edition"],"geometryDate":tracks.date,
                               **({"stationLookup":1} if lookup else {}),
                               "styles":{p["title"]:{"track":k,"speed":p["speed"]} for k,p in physical.items()},
                               "files":{t:v for t,v in files.items() if t in titles},
                               "aliases":{t:v for t,v in files.items() if t not in titles}})

if __name__=="__main__":
    options=sys.argv[4:]
    build(*map(Path,sys.argv[1:4]),set(options)-{"--base"},use_lookup="--base" not in options)
