"""Rebuild only verified gaps in the 2026-11-24 directory. OSM contributors, ODbL."""
from pathlib import Path
import json, runpy, math, sys
base=Path(__file__).resolve().parents[1]
root=base/"Web/station-directory"
lib=runpy.run_path(str(base/"Scripts/build-line-overviews.py"))
tracks=lib["Tracks"](base/"Web/data/rail/detail")
pack=lib["read"](root/"rail-offline/packs.json")
for key in ["101/54"]:
    tile=pack["cells"][key]
    file=base/"Web"/tile["path"]
    import hashlib
    assert hashlib.sha256(file.read_bytes()).hexdigest()==tile["sha256"]
    cx,cy=map(int,key.split("/"))
    ox,oy=cx*lib["E"],cy*lib["E"]
    for ident,name,_,usage,service,x0,y0,x1,y1,shape in lib["read"](file):
        if name not in {"沪昆线","贵阳客车外绕线","贵阳南贵阳客联络线","上牛联络线","小新联络线",""} or service not in {"","crossover"}:continue
        tracks.local[cx,cy].append(((ident,x0+ox,y0+oy,x1+ox,y1+oy),ox,oy,shape))
        if name:tracks.by_name[lib["key"](name)].append((ox,oy,shape))
read,metres,encode=map(lib.get,["read","metres","encode"])
def decode(s):
    return [[y/1e5,x/1e5] for x,y in lib["pairs"](s,0,0)]
idx=read(root/"overviews/index.json")
assert idx["edition"]=="2026-11-24"
def load(title):
    path=root/"overviews"/idx["files"][title]
    data=read(path)
    return path,data,data[title]
def store(path,data):
    if "--write" in sys.argv: lib["write"](path,data)
def offer(line,i,coords):
    first,last=line["pins"][i:i+2]
    ds=[metres(a,b) for a,b in zip(coords,coords[1:])]
    print(line["names"][i:i+2],len(coords),round(sum(ds)),round(metres(first,coords[0])),round(metres(last,coords[-1])))
    assert max(ds)<32000 and min(ds)>0 and sum(ds)<metres(first,last)*1.85
    assert max(metres(first,coords[0]),metres(last,coords[-1]))<800
    line["edges"]=[e for e in line["edges"] if e[:2]!=[i,i+1]]+[[i,i+1,encode(coords)]]
    line["edges"].sort()
def check(line):
    covered=set()
    for a,b,s in line["edges"]:covered.update(range(a,b))
    assert len(covered)==len(line["names"])-1
    for i in range(1,len(line["names"])-1):
        left=[decode(s)[-1] for a,b,s in line["edges"] if b==i]
        right=[decode(s)[0] for a,b,s in line["edges"] if a==i]
        if left and right and not any(j[0]==i for j in line["joins"]):
            d=min(metres(a,b) for a in left for b in right)
            if d>120:
                a,b=min(((a,b) for a in left for b in right),key=lambda p:metres(*p))
                graph=tracks.station_graph(a,b)
                for edge in (tracks.same_way(a,b),graph.route(a,b,None,station=True),graph.route(a,b,None)):
                    if not edge: continue
                    pts=decode(edge)
                    x,y=metres(pts[0],a),metres(pts[-1],b)
                    length=sum(metres(p,q) for p,q in zip(pts,pts[1:]))
                    print("join",line["names"][i],d,length,x,y)
                    if max(x,y)<=120 and d*.55<length<d*1.8+240:
                        line["joins"].append([i,edge])
                        break
                else: raise ValueError(("unresolved",i,d))
def split(shape,pin):
    best=(math.inf,None,None)
    for k,(p,q) in enumerate(zip(shape,shape[1:])):
        c=math.cos(math.radians(pin[0]))
        dx,dy=(q[1]-p[1])*c,q[0]-p[0]
        f=min(1,max(0,((pin[1]-p[1])*c*dx+(pin[0]-p[0])*dy)/max(1e-20,dx*dx+dy*dy)))
        dot=[p[0]+dy*f,p[1]+(q[1]-p[1])*f]
        if metres(dot,pin)<best[0]:best=(metres(dot,pin),k,dot)
    d,k,dot=best
    assert d<180,(d,pin)
    return shape[:k+1]+[dot], [dot]+shape[k+1:]
path,data,line=load("沪昆线")
assert line["names"][4:7]==["春申","新桥","上海松江"]
assert line["names"][91:94]==["上郭关所","新寨所","贵阳"]
members=read(root/"rail-offline/pins.json")
[node]=[r for r in members if r[1]=="新桥" and "沪昆线" in r[5]]
line["pins"][5]=node[2:4]
line.setdefault("stationSources",{})["5"]=["node/"+str(node[0]),"line-member",""]
for i,titles in [(4,["沪昆线"]),(91,["贵阳客车外绕线","沪昆线"])]:
    g=tracks.graph(set(map(lib["key"],titles)))
    a,b,c=line["pins"][i:i+3]
    incoming=next(decode(s)[-1] for x,y,s in line["edges"] if y==i)
    onward=next(decode(s)[0] for x,y,s in line["edges"] if x==i+2)
    shape=g.route(incoming,onward,None) if i==4 else None
    print("through",i,bool(shape),incoming,onward)
    if shape:
        left,right=split(decode(shape),b)
        offer(line,i,left);offer(line,i+1,right)
    else:
        previous=next(decode(s)[0] for x,y,s in line["edges"] if x==i-2)
        longer=tracks.station_graph(previous,b).route(previous,b,None)
        if i==91:
            assert longer
            seg,rest=split(decode(longer),line["pins"][90])
            left,right=split(rest,a)
            offer(line,89,seg)
            offer(line,i-1,left);offer(line,i,right)
            offer(line,i+1,decode(g.route(b,c,None)))
        else:
            for k in [i,i+1]:offer(line,k,decode(g.route(*line["pins"][k:k+2],None)))
for i in [4,5,6,89,90,91,92,93]:
    left=next(decode(s)[-1] for x,y,s in line["edges"] if y==i)
    right=next(decode(s)[0] for x,y,s in line["edges"] if x==i)
    link=next((decode(s) for x,s in line["joins"] if x==i),None)
    if link and (metres(left,right)<=120 or max(metres(left,link[0]),metres(right,link[-1]))>120):
        line["joins"]=[e for e in line["joins"] if e[0]!=i]
check(line)
store(path,data)
path,data,line=load("南唐联络线")
assert line["names"]==["南昌南","唐村所"]
db=read(root/"rail-offline/passenger-track-v1.json")
node=11238297220
assert node in db["stations"]["南昌南"]
points=[]
for way in [685031840,685031840,912993506,912993511,477692211,1213043118,1498348373,878885675]:
    [edge]=[r for r in db["edges"] if r[1]==node and r[2]==way]
    assert edge[3] in ["京九线","南唐联络线"] and edge[4]<=0
    node=edge[0]
    part=[[x/1e6,y/1e6] for x,y in lib["pairs"](edge[-1],0,0)][::-1]
    assert not points or part[0]==points[-1]
    points.extend(part[1:] if points else part)
assert node in db["stations"]["唐村线路所"]
offer(line,0,points)
check(line)
store(path,data)
