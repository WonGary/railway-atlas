"""Build dated offline fragments from two archived public OSM views of the same named railway.

Inputs: directory with the four Overpass JSONs and public March routing JSON, new output.
No account, passport, date of travel or route of an individual passenger is an input.
"""
import argparse
import collections
import hashlib
import itertools
import json
import math
from pathlib import Path

EARTH = 111195
FIRST, LAST = "2026-03-28", "2026-05-01"
# Historical Lulu line, map name, OSM ref, raw filenames, boarding/control anchors.
# The terminal anchors at 安庆 / 庐山 are original atlas track endpoints, not a straight
# connector to a station centroid. Other pins are the published station directory.
LINES = [
    ("安庆联络线", "安庆联络线", "6646", "anqing-link",
     [("安庆", 30.55201, 117.06046), ("安庆西", 30.67465, 116.85903)]),
    ("京港安九段", "京港高速线", "3003", "anjiu-line",
     [("安庆西", 30.67465, 116.85903), ("潜山", 30.576305, 116.612055),
      ("太湖南", 30.410779, 116.357932), ("宿松东", 30.153337, 116.170298),
      ("黄梅东", 30.063894, 115.96756), ("庐山", 29.60008, 115.87582)])
]


def distance(a, b):
    return EARTH * math.hypot(a[0]-b[0], (a[1]-b[1])*math.cos(math.radians((a[0]+b[0])/2)))


def project(point, a, b):
    c=math.cos(math.radians(point[0]))
    dy,dx=b[0]-a[0],(b[1]-a[1])*c
    t=min(1,max(0,((point[0]-a[0])*dy+(point[1]-a[1])*c*dx)/max(1e-18,dx*dx+dy*dy)))
    q=(a[0]+t*dy,a[1]+t*(b[1]-a[1]))
    return distance(q,point),q,t


def projections(points, anchor):
    best=min((d,i+t,q) for i,(a,b) in enumerate(zip(points,points[1:])) for d,q,t in [project(anchor,a,b)])
    return best


def clip(path, a, b):
    start,x=a;end,y=b
    if not start<end: raise ValueError("reversed stop order")
    return [x]+[p for i,p in enumerate(path) if start<i<end]+[y]


def length(p): return sum(distance(a,b) for a,b in zip(p,p[1:]))


def samples(p, step=70):
    yield p[0]
    remaining=step
    for a,b in zip(p,p[1:]):
        size=distance(a,b)
        while remaining<=size:
            f=remaining/size
            yield (a[0]+f*(b[0]-a[0]),a[1]+f*(b[1]-a[1]))
            remaining+=step
        remaining-=size
    yield p[-1]


def agrees(a,b):
    def follows(a,b):
        cursor=0
        for p in a:
            dst,j=min((distance(p,b[i]),i) for i in range(cursor,min(cursor+6,len(b))))
            if dst>150:return False
            cursor=j
        return cursor>=len(b)-2
    a,b=list(samples(a)),list(samples(b))
    return follows(a,b) and follows(b,a)


def chains(data, anchors, name, ref):
    points={};graph=collections.defaultdict(set)
    for row in data:
        t=row["tags"]
        if (row["type"],t.get("railway"),t.get("usage"),t.get("name"),t.get("ref"),t.get("service"))!=("way","rail","main",name,ref,None):
            raise ValueError("not a main track on the certified line")
        if len(row["nodes"])!=len(row["geometry"]):raise ValueError("incomplete vertices")
        for node,p in zip(row["nodes"],row["geometry"]):
            q=(p["lat"],p["lon"])
            if points.setdefault(node,q)!=q:raise ValueError("node coordinates disagree")
        for a,b in zip(row["nodes"],row["nodes"][1:]):
            graph[a].add(b);graph[b].add(a)
    rem=set(points);curves=set()
    while rem:
        group={min(rem)};work=list(group)
        while work:
            for n in graph[work.pop()]-group:group.add(n);work.append(n)
        rem-=group
        edges=sum(len(graph[n]) for n in group)//2
        if edges!=len(group)-1:
            raise ValueError("a loop needs a separately verified through path")
        leaves=sorted(n for n in group if len(graph[n])==1)
        if len(leaves)>16:raise ValueError("too many branches")
        for a,b in itertools.permutations(leaves,2):
            parent={a:None};todo=[a]
            while todo and b not in parent:
                n=todo.pop()
                for j in graph[n]-parent.keys():parent[j]=n;todo.append(j)
            p=[];n=b
            while n is not None:p.append(points[n]);n=parent[n]
            p.reverse()
            stops=[projections(p,(lat,lon)) for _,lat,lon in anchors]
            if max(s[0] for s in stops)>120 or any(u[1]>=v[1] for u,v in zip(stops,stops[1:])):continue
            cuts=tuple(tuple(clip(p,u[1:],v[1:])) for u,v in zip(stops,stops[1:]))
            curves.add(cuts)
    if not curves:raise ValueError("no complete track passing through every anchor")
    curves=sorted(curves)
    for a,b in itertools.combinations(curves,2):
        if not all(agrees(x,y) for x,y in zip(a,b)):raise ValueError("parallel alignments disagree")
    return curves


def digest(data):return hashlib.sha256(data).hexdigest()


def build(src, topology, out):
    result={"version":1,"start":FIRST,"end":LAST,"attribution":"© OpenStreetMap contributors · ODbL 1.0",
            "source":"historical Overpass mainline geometry; see Portable/build-passport-mapped-lines.py","sources":{},"pieces":[]}
    lulu=json.loads(topology.read_bytes())
    if lulu["edition"]!=FIRST:raise ValueError("unexpected topology edition")
    for provider,name,ref,stem,anchors in LINES:
        snapshots=[]
        for date in [FIRST,LAST]:
            f=src/(stem+"-"+date.replace("-","")+".json");raw=f.read_bytes();d=json.loads(raw)
            if d.get("remark") or d["version"]!=0.6 or not d["elements"] or any(w["timestamp"]>date+"T00:00:00Z" for w in d["elements"]):
                raise ValueError("incomplete map snapshot")
            # The server's response also contains OSM contributor metadata.
            # Only way references and public geometry are needed in the app.
            snapshots.append(sorted((w["id"],w["version"],w["nodes"],w["geometry"],w["tags"]) for w in d["elements"]))
            result["sources"][f.name]={"sha256":digest(raw),"wayVersions":[[w["id"],w["version"]] for w in sorted(d["elements"],key=lambda w:w["id"])]}
        if snapshots[0]!=snapshots[1]:raise ValueError("geometry or line identity changed across dates")
        lines=[l for l in lulu["routing"]["lines"] if l["name"]==provider]
        if len(lines)!=1:raise ValueError("ambiguous provider line")
        ordered=lines[0]["stations"];lnames=[v["name"] for v in ordered]
        chunks=chains(d["elements"],anchors,name,ref)
        for i,(left,right) in enumerate(zip(anchors,anchors[1:])):
            a,b=left[0],right[0]
            if not all(lnames.count(n)==1 for n in (a,b)):raise ValueError("ambiguous station")
            x,y=lnames.index(a),lnames.index(b)
            section=ordered[min(x,y):max(x,y)+1][::1 if x<y else -1]
            nodes=[[s["name"],s["code"],abs(s["kilometre"]-section[0]["kilometre"])] for s in section]
            paths={tuple((int(round(p[0]*1e7)),int(round(p[1]*1e7))) for p in chain[i]) for chain in chunks}
            km=nodes[-1][-1]
            if any(abs(length(chain[i])/1000-km)>max(2.0,km*0.05) for chain in chunks):raise ValueError("line kilometre mismatch")
            result["pieces"].append({"line":provider,"nodes":nodes,"paths":sorted(paths)})
    with out.open("x",encoding="utf8") as f:
        json.dump(result,f,ensure_ascii=False,separators=(",",":"),sort_keys=True)
    print(len(result["pieces"]),"mapped line fragments",digest(out.read_bytes()))


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    for k in ["snapshots","topology","output"]:parser.add_argument(k,type=Path)
    a=parser.parse_args();build(a.snapshots,a.topology,a.output)
