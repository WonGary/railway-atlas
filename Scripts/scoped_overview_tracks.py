"""Fill missing adjacent intervals from the physical line explicitly named by a directory section.

The directory's station occurrences and mileage stay authoritative. Nearby tracks are not aliases.
Only original vertices connect distinct segments. Interior anchor samples belong to a single edge.
"""
import argparse
import collections
import functools
import hashlib
import heapq
import importlib.util
import json
import math
from pathlib import Path
import re
from scipy.spatial import cKDTree

def matches_line(rule, names, edition):
    if not names or edition != rule["edition"] or [names[0], names[-1]] != rule["ends"]:
        return False
    it = iter(names)
    return all(any(n == via for n in it) for via in rule["via"])

def physical_name(title, names, edition, approved):
    if title in approved:
        rule=approved[title]
        return rule.get("track") if matches_line(rule, names, edition) else None
    form=re.fullmatch(r"(.+?线)(?:[^线（）()]{1,8}段|\([^()]+\)|（[^（）]+）)",title)
    return form[1] if form else None

class TrackGraph:
    def __init__(self,g,raw):
        self.g=g;self.pts=[];self.edges=[]; ends={};segments={}
        def node(p):
            i=len(self.pts);self.pts.append(p);self.edges.append([]);return i
        def vertex(p):
            if p not in ends:ends[p]=node(p)
            return ends[p]
        for way,ox,oy,encoded in sorted(raw):
            path=list(g.pairs(encoded,ox,oy))
            for a,b in zip(path,path[1:]):
                if a==b:continue
                if b<a:a,b=b,a
                if (a,b) in segments:continue
                segments[a,b]=way
                steps=max(1,math.ceil(math.dist(a,b)/110))
                length=g.metres(g.ll(a),g.ll(b))/steps
                prev=vertex(a)
                for k in range(1,steps+1):
                    i=vertex(b) if k==steps else node(tuple(x+(y-x)*k/steps for x,y in zip(a,b)))
                    self.edges[prev].append((i,length,way));self.edges[i].append((prev,length,way));prev=i
        self.tree=cKDTree(self.pts) if self.pts else None
        self.component=[-1]*len(self.pts)
        for i in range(len(self.pts)):
            if self.component[i]>=0:continue
            self.component[i]=i;q=[i]
            while q:
                for j,_,_ in self.edges[q.pop()]:
                    if self.component[j]<0:self.component[j]=i;q.append(j)

    def anchors(self,p):
        if not p or not self.tree:return {}
        xy=self.g.xy(p);scale=40030230/self.g.WORLD*math.cos(math.radians(p[0]));a={}
        for i in self.tree.query_ball_point(xy,450/scale):
            item=(math.dist(xy,self.pts[i])*scale,i)
            c=self.component[i]
            if c not in a or item<a[c]:a[c]=item
        return a

    def path(self,left,right,km):
        if not isinstance(km,(int,float)) or km<=0:return None
        expected=km*1000; tol=max(1250,expected*.12)
        lo=max(100,expected*.60,expected-tol);hi=min(expected*1.55+100,expected+tol)
        options=[]
        for c in sorted(left.keys()&right.keys()):
            da,a=left[c];db,b=right[c]
            if a==b:continue
            dist={a:0}; prev={}; todo=[(0,a)]
            while todo:
                cost,i=heapq.heappop(todo)
                if cost!=dist[i]:continue
                if i==b:break
                for j,length,way in self.edges[i]:
                    v=cost+length
                    if v<=hi and v<dist.get(j,math.inf):
                        dist[j]=v;prev[j]=(i,way);heapq.heappush(todo,(v,j))
            if b not in prev or not lo<=dist[b]<=hi:continue
            path=[b];ways=[];n=b
            while n!=a:
                n,w=prev[n];path.append(n)
                if not ways or ways[-1]!=w:ways.append(w)
            pts=[self.pts[i] for i in reversed(path)]
            scale=40030230/self.g.WORLD*math.cos(math.radians(self.g.ll(pts[0])[0]))
            shape=self.g.encode([self.g.ll(p) for p in self.g.simplify(pts,10/scale)])
            options.append((da+db+abs(dist[b]-expected)*.15,shape,{"trackM":round(dist[b]),"km":km,
                          "snapM":[round(da,1),round(db,1)],"ways":list(reversed(ways))}))
        if not options:return None
        _,shape,proof=min(options,key=lambda item:(item[0],item[1]))
        return shape,proof

class Completer:
    def __init__(self,g,cells,national):
        self.g=g;self.edition=national["edition"];self.raw=collections.defaultdict(list)
        rules=g.read(g.HERE/"section-track-names.json")
        self.names={t:physical_name(t,[s[0] for s in stops],self.edition,rules) for t,stops in national["lines"]}
        self.sections={
            t: {entry["slot"]: entry for entry in rules[t]["sections"]}
            for t,stops in national["lines"] if t in rules and rules[t].get("sections")
            and matches_line(rules[t], [s[0] for s in stops], self.edition)
        }
        self.by_way = collections.defaultdict(list)
        wanted_ways = {w for slots in self.sections.values() for entry in slots.values() for w in entry["ways"]}
        wanted={g.key(n) for n in self.names.values() if n}; seen=set()
        meta=g.read(cells/"index.json")
        assert (meta["zoom"],meta["extent"])==(7,g.E)
        for tile,f in sorted(meta["cells"].items()):
            x,y=(int(i)*g.E for i in tile.split("/"))
            for wid,label,_,usage,service,x0,y0,x1,y1,s in g.read(cells/f):
                if not label or service or usage in ("industrial","military","tourism"):continue
                labels={g.key(n) for n in re.split("[;/；、]",label)}
                keys=labels & wanted
                if not keys and wid not in wanted_ways:continue
                uid=(wid,x+x0,y+y0,x+x1,y+y1)
                if uid in seen:continue
                seen.add(uid)
                if wid in wanted_ways:self.by_way[wid].append((labels, (wid,x,y,s)))
                for key in keys:self.raw[key].append((wid,x,y,s))

    @functools.lru_cache(maxsize=2)
    def graph(self,key):return TrackGraph(self.g,self.raw[key])

    def section_path(self, rule, left, right):
        if not left or not right:
            return None
        expected = rule["ways"]
        allowed = {self.g.key(name) for name in rule["tracks"]}
        raw = [part for w in expected for labels,part in self.by_way[w] if labels & allowed]
        graph = TrackGraph(self.g, raw)
        result = graph.path(graph.anchors(left), graph.anchors(right), rule["km"])
        if not result or result[1]["ways"] != expected or max(result[1]["snapM"]) > 120:
            return None
        return result

    def extend(self,title,stops,row):
        name=self.names[title];n=len(stops)
        section_rules=self.sections.get(title,{})
        graph=self.graph(self.g.key(name)) if name and self.raw.get(self.g.key(name)) else None
        if not graph and not section_rules:return []
        assert row["names"]==[s[0] for s in stops] and len(row["pins"])==n
        filled={i for a,b,_ in row["edges"] for i in range(a,b)}
        if len(filled)==n-1:return []
        anchors=[graph.anchors(p) for p in row["pins"]] if graph else []
        added=[]
        touched=set()
        for i in range(n-1):
            if i in filled or stops[i][1] is None or stops[i+1][1] is None:continue
            km=stops[i+1][1]-stops[i][1]
            rule=section_rules.get(i)
            if rule and row["names"][i:i+2] == rule["stops"] and km == rule["km"]:
                result=self.section_path(rule,*row["pins"][i:i+2])
                track=" / ".join(rule["tracks"])
            else:
                result=graph.path(anchors[i],anchors[i+1],km) if graph else None
                track=name
            if not result:continue
            shape,proof=result;row["edges"].append([i,i+1,shape]);touched.update((i,i+1))
            added.append({"slot":i,"stops":row["names"][i:i+2],"track":track,
                          "shapeSHA256":hashlib.sha256(shape.encode()).hexdigest(),**proof})
        if not added:return []
        row["edges"].sort()
        # Existing joins must stay intact. New intervals only change the gap state at their own ends.
        joins={i for i,_ in row["joins"]}; gaps=set(row["gaps"]); ends=collections.defaultdict(lambda:[[],[]])
        for a,b,s in row["edges"]:
            if a not in touched and b not in touched:continue
            pts=list(self.g.pairs(s,0,0))
            def coord(p):return (p[1]/1e5,p[0]/1e5)
            ends[a][1].append(coord(pts[0]));ends[b][0].append(coord(pts[-1]))
        for i in touched-joins:
            left,right=ends[i]
            if left and right:
                if any(self.g.metres(a,b)<=120 for a in left for b in right):gaps.discard(i)
                else:gaps.add(i)
        row["gaps"]=sorted(gaps)
        return added

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("--source",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True);args=p.parse_args()
    root=args.source; d=root/"Web/station-directory"; out=args.output
    out.mkdir(exist_ok=False)
    spec=importlib.util.spec_from_file_location("overview_core",root/"Scripts/build-line-overviews.py")
    g=importlib.util.module_from_spec(spec);spec.loader.exec_module(g)
    nat=json.loads((d/"national.js").read_text().split(" = ",1)[1].rstrip(";\n "))
    c=Completer(g,root/"Web/data/rail/detail",nat)
    idx=g.read(d/"overviews/index.json")["files"]; buckets={}; changed=set(); audit={}
    for title,stops in nat["lines"]:
        if not c.names[title] and title not in c.sections:continue
        f=idx[title]
        if f not in buckets:buckets[f]=g.read(d/"overviews"/f)
        result=c.extend(title,stops,buckets[f][title])
        if result:audit[title]=result;changed.add(f)
    for f in sorted(changed):g.write(out/f,buckets[f])
    g.write(out/"evidence.json",audit)
    print(len(audit),"lines;",sum(map(len,audit.values())),"new intervals;",len(changed),"changed shards")
