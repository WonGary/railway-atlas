"""Infer adjacent shared running sections from directory evidence and a unique physical path."""
from collections import defaultdict
from functools import lru_cache
from heapq import heappop, heappush
from math import cos, dist, radians
import re


def distances(adj, start, limit):
    found, parent, queue = {start: 0.0}, {}, [(0.0, start)]
    while queue:
        cost, u = heappop(queue)
        if cost != found[u]:
            continue
        for v, (length, way) in adj[u].items():
            new = cost + length
            if new <= limit and new < found.get(v, float("inf")):
                found[v], parent[v] = new, (u, way)
                heappush(queue, (new, v))
    return found, parent


def bridges(adj, nodes, start):
    """Undirected Tarjan bridges, iterative to allow long original polylines."""
    order, low, parent, result = {start: 0}, {start: 0}, {}, set()
    stack = [(start, iter(adj[start]))]
    while stack:
        u, children = stack[-1]
        v = next(children, None)
        if v is None:
            stack.pop()
            if u in parent:
                p = parent[u]
                if low[u] > order[p]:
                    result.add((min(u, p), max(u, p)))
                low[p] = min(low[p], low[u])
        elif v in nodes and v != parent.get(u):
            if v in order:
                low[u] = min(low[u], order[v])
            else:
                parent[v] = u
                low[v] = order[v] = len(order)
                stack.append((v, iter(adj[v])))
    return result


def projection(p, a, b):
    x, y = b[0]-a[0], b[1]-a[1]
    f = max(0.0, min(1.0, ((p[0]-a[0])*x+(p[1]-a[1])*y)/(x*x+y*y)))
    return f, (a[0]+f*x, a[1]+f*y)


def track_key(g, title):
    # Directory sections retain the base line's designation, e.g. 锡乌线锡霍段.
    section = re.fullmatch(r"(.+?线)(?:[^线（）()]{1,8}段|\([^()]+\)|（[^（）]+）)", title)
    return g.key(section[1] if section else title)


class SharedSections:
    def __init__(self, g, cells, national):
        self.g, self.cells = g, cells
        self.meta = g.read(cells/"index.json")
        assert (self.meta["zoom"], self.meta["extent"]) == (7, g.E)
        self.pairs, self.at = defaultdict(list), defaultdict(set)
        for title, stops in national["lines"]:
            for name, _ in stops:
                self.at[name].add(track_key(g, title))
            for (a,x),(b,y) in zip(stops,stops[1:]):
                if a != b and x is not None and y is not None and y > x:
                    self.pairs[tuple(sorted((a,b)))].append((title,y-x))

    @lru_cache(maxsize=12)
    def cell(self, tile):
        f = self.meta["cells"].get(tile)
        return self.g.read(self.cells/f) if f else ()

    def source_ways(self, a, b, upper, scale):
        # Any route shorter than upper stays in this box around its midpoint.
        pad = upper*.54/scale + 250/scale
        mid = tuple((x+y)/2 for x,y in zip(a,b))
        x0,y0 = [x-pad for x in mid]; x1,y1 = [x+pad for x in mid]
        E = self.g.E
        seen = set()
        for cx in range(int(x0//E), int(x1//E)+1):
            for cy in range(int(y0//E), int(y1//E)+1):
                ox,oy=cx*E,cy*E
                for wid,label,_,usage,service,l,t,r,d,text in self.cell(f"{cx}/{cy}"):
                    if service or usage in ("industrial","military","tourism"):
                        continue
                    key=(wid,ox+l,oy+t,ox+r,oy+d)
                    if key in seen or key[1]>x1 or key[3]<x0 or key[2]>y1 or key[4]<y0:
                        continue
                    seen.add(key)
                    yield wid,label,tuple(self.g.pairs(text,ox,oy))

    def resolve(self, title, stops, pins, slot, seam=None):
        g = self.g
        (left,lk),(right,rk) = stops[slot:slot+2]
        p,q = pins[slot:slot+2]
        if left == right or not p or not q or lk is None or rk is None or not 2 <= rk-lk <= 60:
            return None,"inputs"
        if any(stops.count(item)>1 for item in stops[slot:slot+2]):
            return None,"repeated-occurrence"
        target = (rk-lk)*1000
        # Kilometres in the station directory are rounded; do not accept a different-length branch.
        tol = max(550, min(1700, target*.09))
        a,b = g.xy(p),g.xy(q)
        scale = 40030230/g.WORLD*cos(radians((p[0]+q[0])/2))
        upper = target+tol+250
        if dist(a,b)*scale>upper:
            return None,"mileage"
        runs = list(self.source_ways(a,b,upper,scale))
        result,reason=self.route(title,left,right,a,b,target,tol,scale,runs)
        if not result and seam and sum(p is not None for p in seam) == 1 \
                and reason in ("competing-tracks","disconnected","unrelated-or-unnamed"):
            # A stitch point from an existing adjacent edge disambiguates
            # platforms. Keep the original station as a distance constraint.
            given=tuple(s is not None for s in seam)
            if all(s is None or g.metres(s,pin)<=120 for s,pin in zip(seam,(p,q))):
                result,reason=self.route(title,left,right,
                    g.xy(seam[0]) if given[0] else a,g.xy(seam[1]) if given[1] else b,
                    target,tol,scale,runs,known=given)
        if result:
            shape,proof=result
            points=[[y/1e5,x/1e5] for x,y in g.pairs(shape,0,0)]
            for j,other in enumerate(pins):
                if j in (slot,slot+1) or not other or min(g.metres(other,p),g.metres(other,q))<200:
                    continue
                if g.metres(other,p)+g.metres(other,q)>upper*1.02:continue
                for x,y in zip(points,points[1:]):
                    f,near=projection(g.xy(other),g.xy(x),g.xy(y)) if x!=y else (0,g.xy(x))
                    if dist(g.xy(other),near)*scale<100:return None,"out-of-order-station"
        return result,reason

    def route(self,title,left,right,a,b,target,tol,scale,runs,known=(False,False)):
        g=self.g
        upper=target+tol+250
        source,target_node=0,1
        positions=[a,b]; ids={}; adj=[{},{}]; labels={}
        ends={p for _,_,pts in runs if pts for p in (pts[0],pts[-1])}
        def node(key,p):
            if key not in ids:
                ids[key]=len(positions);positions.append(p);adj.append({})
            return ids[key]
        def edge(u,v,w):
            if u!=v:
                length=dist(positions[u],positions[v])*scale
                adj[u].setdefault(v,(length,w)); adj[v].setdefault(u,(length,w))
        for wid,label,pts in runs:
            labels[wid]={g.key(s) for s in re.split("[;/；、]",label) if s}
            # Only original way vertices can change ways. Interior intersections without
            # an original way end stay separate; an interpolated snap never joins tracks.
            for j,(u,v) in enumerate(zip(pts,pts[1:])):
                if u==v: continue
                if min(dist(u,a)+dist(u,b),dist(v,a)+dist(v,b))*scale > upper*1.025+dist(u,v)*scale:
                    continue
                def raw(p):
                    return node(("junction",p) if p in ends else (wid,p),p)
                nu,nv=raw(u),raw(v)
                splits=[(0,nu),(1,nv)]
                for virtual,p in ((source,a),(target_node,b)):
                    if not (min(u[0],v[0])-125/scale<=p[0]<=max(u[0],v[0])+125/scale and
                            min(u[1],v[1])-125/scale<=p[1]<=max(u[1],v[1])+125/scale): continue
                    f,pt=projection(p,u,v)
                    if dist(p,pt)*scale>(2.5 if known[virtual] else 120):continue
                    n=nu if f==0 else nv if f==1 else node((wid,j,pt,"snap"),pt)
                    splits.append((f,n));edge(virtual,n,0)
                splits.sort()
                for (_,x),(_,y) in zip(splits,splits[1:]):
                    edge(x,y,wid)
                if len(adj)>24000:return None,"dense"
        da,parent=distances(adj,source,upper)
        if target_node not in da:return None,"disconnected"
        db,_=distances(adj,target_node,upper)
        usable={u for u,c in da.items() if c+db.get(u,float("inf"))<=upper}
        fixed=bridges(adj,usable,source)
        n=target_node;path=[];ways=[]; core=0; way_lengths=defaultdict(float); uncertain=False
        while n!=source:
            prev,w=parent[n]
            if w:
                path.append(n)
                length=adj[prev][n][0];way_lengths[w]+=length
                if not ways or ways[-1]!=w:ways.append(w)
                if min(da[prev],db[n])>150 or length>320:
                    core+=1
                    if (min(prev,n),max(prev,n)) not in fixed:uncertain=True
            elif n!=target_node:
                path.append(n)
            n=prev
        path.reverse();ways.reverse()
        metres=sum(way_lengths.values())
        if not core or len(path)<2 or abs(metres-target)>tol:return None,"mileage"
        if uncertain and not any(known):return None,"competing-tracks"
        own=track_key(g,title)
        if ((known[0] and own not in labels[ways[0]]) or
                (known[1] and own not in labels[ways[-1]])):return None,"seam-line"
        donors={track_key(g,t) for t,k in self.pairs[tuple(sorted((left,right)))] if t!=title and abs(k-target/1000)<=1}
        own_length=sum(v for w,v in way_lengths.items() if own in labels[w])
        if all(own in labels[w] for w in ways):return None,"not-shared"
        def prefix_then_foreign(ordered,far):
            first=next((i for i,w in enumerate(ordered) if own not in labels[w]),0)
            if first==0 or own_length<max(450,target*.08):return set()
            return set.intersection(set(far),*(labels[w] for w in ordered[first:]))
        # One donor for the whole section, or one change from the target line to
        # a single foreign line independently catalogued at the far endpoint.
        whole = set.intersection(set(donors),*(labels[w] for w in ways))
        tail = prefix_then_foreign(ways,self.at[right]) | prefix_then_foreign(ways[::-1],self.at[left])
        if not (whole or tail):return None,"unrelated-or-unnamed"
        points=[positions[u] for u in path]
        if uncertain:
            # Several adjacent main tracks may trace the same map corridor.
            # Every alternative with a feasible length must stay within it;
            # a separately named line never qualifies as a near-duplicate.
            corridor=whole|tail|{own}; limit=16/scale
            chain=list(zip(points,points[1:]))
            if len(chain)*len(usable)>2_000_000:return None,"dense"
            for u in sorted(usable):
                for v,(length,w) in adj[u].items():
                    if not w or v<=u or v not in usable or (u,v) in fixed:continue
                    if min(da[u]+length+db[v],da[v]+length+db[u])>upper:continue
                    if labels[w] and not labels[w]<=corridor:return None,"competing-tracks"
                    x,y=positions[u],positions[v]
                    count=max(1,int(length//20)+1)
                    for k in range(count+1):
                        p=tuple(a+(b-a)*k/count for a,b in zip(x,y))
                        if not any(a!=b and dist(p,projection(p,a,b)[1])<=limit for a,b in chain):
                            return None,"competing-tracks"
        ll=[g.ll(p) for p in g.simplify(points,8/scale)]
        measured=sum(g.metres(x,y) for x,y in zip(ll,ll[1:]))
        if abs(measured-target)>tol:return None,"mileage"
        return (g.encode(ll),{"ways":ways,"tracks":sorted({k for w in ways for k in labels[w]}),
                 "metres":round(measured),"evidence":"adjacent-track-corridor" if any(known) else
                 ("shared-station-pair" if whole else "connected-line-change"),
                 "geometryDate":self.meta["geometryDate"]}),"ok"

    def extend(self,title,stops,row):
        assert row["names"]==[s[0] for s in stops]
        g=self.g; covered={i for a,b,_ in row["edges"] for i in range(a,b)}
        ends=defaultdict(list); seam_ends=defaultdict(list)
        for a,b,e in row["edges"]:
            points=list(g.pairs(e,0,0))
            ends[a].append(points[0]);ends[b].append(points[-1])
            if b==a+1 and str(a) not in row.get("sharedSections",{}):
                seam_ends[a].append(points[0]);seam_ends[b].append(points[-1])
        added={};reasons=defaultdict(int)
        def ll(p):return [p[1]/1e5,p[0]/1e5]
        for i in range(len(stops)-1):
            if i in covered:continue
            seam=tuple(ll(seam_ends[j][0]) if len(seam_ends[j])==len(ends[j])==1 else None for j in (i,i+1))
            result,why=self.resolve(title,stops,row["pins"],i,seam=seam)
            if result:
                shape,proof=result; pts=list(g.pairs(shape,0,0))
                if any(g.metres(ll(got),ll(prior))>120 for at,got in ((i,pts[0]),(i+1,pts[-1])) for prior in ends[at]):
                    why="station-seam"
                else:
                    row["edges"].append([i,i+1,shape])
                    ends[i].append(pts[0]);ends[i+1].append(pts[-1])
                    added[str(i)]=proof
            reasons[why]+=1
        if added:
            row["edges"].sort()
            row.setdefault("sharedSections",{}).update(added)
        return added,reasons


if __name__=="__main__":
    import argparse, importlib.util, json
    from collections import Counter
    from pathlib import Path
    parser=argparse.ArgumentParser(description="Only emit affected complete shards; do not overwrite the index")
    parser.add_argument("directory",type=Path);parser.add_argument("cells",type=Path)
    parser.add_argument("output",type=Path);args=parser.parse_args()
    spec=importlib.util.spec_from_file_location("overview",Path(__file__).with_name("build-line-overviews.py"))
    g=importlib.util.module_from_spec(spec);spec.loader.exec_module(g)
    n=json.loads((args.directory/"national.js").read_text().split(" = ",1)[1].rstrip(";\n "))
    overview=args.directory/"overviews"; index=g.read(overview/"index.json")
    assert n["edition"]==index["edition"]
    shared=SharedSections(g,args.cells,n); catalog=dict(n["lines"])
    args.output.mkdir(exist_ok=False)
    audit={}; reasons=Counter(); nlines=0
    for f in sorted(set(index["files"].values())):
        bucket=g.read(overview/f);changed=False
        for title,row in bucket.items():
            nlines+=1
            additions,why=shared.extend(title,catalog[title],row);reasons.update(why)
            if additions:
                changed=True
                audit[title]=[{**proof,"slot":int(i),"stations":row["names"][int(i):int(i)+2]}
                              for i,proof in additions.items()]
        if changed:g.write(args.output/f,bucket)
    g.write(args.output/"evidence.json",{"edition":n["edition"],"geometryDate":shared.meta["geometryDate"],
            "linesChecked":nlines,"results":dict(reasons),"additions":audit})
    print(nlines,"lines checked;",dict(reasons),";",len(audit),"lines improved",flush=True)
