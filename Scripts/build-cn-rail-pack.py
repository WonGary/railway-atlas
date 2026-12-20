"""Build the distributable OSM railway pack. Standard library only; offline by default.

The only network operation is the explicit --refresh-members step. Never use
the train timetable, third-party schematic maps, or name-only geocoding here.
"""
import argparse
import collections
import datetime
import hashlib
import json
import math
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WEB = ROOT / "Web"
BASE = WEB / "station-directory/rail-offline"
DETAIL = WEB / "data/rail/detail"
FROZEN = ROOT / "Scripts/line-overview-inputs/offline-rail-members.json"
QUERY = """PREFIX r:<https://www.openstreetmap.org/relation/>
PREFIX k:<https://www.openstreetmap.org/wiki/Key:>
PREFIX osm:<https://www.openstreetmap.org/>
PREFIX geo:<http://www.opengis.net/ont/geosparql#>
SELECT ?rel ?title ?pos ?s ?kind ?n ?w WHERE {
 { SELECT ?rel ?title WHERE { ?rel k:route "railway"; k:name ?title . FILTER(REGEX(?title,"[一-龥]")) } }
 ?rel r:member ?m. ?m r:member_pos ?pos; r:member_id ?s.
 ?s a osm:node; k:railway ?kind; k:name ?n; geo:hasGeometry/geo:asWKT ?w.
 VALUES ?kind {"station" "halt" "junction" "yard" "service_station"} }"""
GAN_WAYS = """PREFIX r:<https://www.openstreetmap.org/relation/> PREFIX osm:<https://www.openstreetmap.org/>
SELECT ?w WHERE { r:7951311 r:member/r:member_id ?w . ?w a osm:way }"""
REL_WAYS="""PREFIX r:<https://www.openstreetmap.org/relation/> PREFIX k:<https://www.openstreetmap.org/wiki/Key:>
PREFIX osm:<https://www.openstreetmap.org/>
SELECT ?rel ?title (GROUP_CONCAT(DISTINCT STRAFTER(STR(?way),"/way/");separator=",") AS ?ways) WHERE {
 {SELECT ?rel ?title WHERE {?rel k:route "railway"; k:name ?title. FILTER(REGEX(?title,"[一-龥]"))}}
 ?rel r:member/r:member_id ?way. ?way a osm:way.} GROUP BY ?rel ?title"""
GAN = 7951311
SOURCE = "https://qlever.dev/api/osm-planet"
URBAN = re.compile(r"地铁|地下铁|輕軌|轻轨|有轨电车|有軌電車|单轨|單軌|市域快轨|磁浮|磁悬浮|磁浮|捷運|捷运|地下鉄|路面電車")
GENERIC = re.compile(r"^(?:[上下]行(?:线|正线)?|[到发货正牵走渡联络专]线|[上下]行联络线|站线|正线|侧线|安全线|牵出线|联络线|专用线|货物线|货运线|[0-9一二三四五六七八九十单双ⅠⅡⅢⅣⅤ]+[道线]?|无名.*|.*(?:站台|站房|站场|站線|车站|车辆段|停车场|动车所))$")
GP = 128 * 262144
BUCKETS = 16
def read(p): return json.loads(p.read_bytes())
def compact(obj): return (json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n").encode()
def revision_info(folder, version):
    # The version is a content hash, not an ordered date. Keep the sequence
    # stable for reproducible rebuilds and advance it on a changed data set.
    names = ["catalog.json", "pins.json", "coarse.json"] + [f"shape-{i:02}.json" for i in range(BUCKETS)]
    files = {}
    for name in names:
        data = (folder / name).read_bytes()
        files[name] = dict(bytes=len(data), sha256=h(data))
    path = folder / "packs.json"
    old = read(path) if path.exists() else {}
    revision = old.get("revision", 0)
    if old.get("baseFiles") != files or old.get("version") != version:
        revision += 1
    return dict(revision=revision, baseFiles=files)

def write(p, data):
    p.parent.mkdir(parents=True, exist_ok=True)
    if not p.exists() or p.read_bytes() != data: p.write_bytes(data)
def h(data): return hashlib.sha256(data).hexdigest()
def fetch(query):
    return subprocess.check_output(["curl","-fsSL","--connect-timeout","8","--max-time","95","-G",SOURCE,
        "--data-urlencode","query="+query,"-H","Accept: text/tab-separated-values"], text=True)
def osm_id(uri): return int(uri.rstrip(">").rsplit("/",1)[1])
def freeze(tsv, ways, network, date):
    rels = {}
    for line in tsv.splitlines()[1:]:
        r,t,pos,node,kind,n,w = line.split("\t")
        xy=re.fullmatch(r"POINT\(([-.\d]+) ([-.\d]+)\)",w)
        if not xy: continue
        x,y=map(float,xy.groups())
        if not (73<=x<=135.5 and 18<=y<=54): continue
        name=json.loads(t); rid=osm_id(r)
        if URBAN.search(name): continue
        try: label=json.loads(n)
        except json.JSONDecodeError: continue  # malformed literal in QLever TSV; do not guess its spelling
        rels.setdefault((name,rid),set()).add((int(pos),osm_id(node),json.loads(kind),label,y,x))
    local=set()
    for f in read(DETAIL/"index.json")["cells"].values():
        local.update(r[0] for r in read(DETAIL/f) if eligible(r))
    memberships=[]
    for line in network.splitlines()[1:]:
        uri,title,ids=line.split("\t");n=json.loads(title)
        if URBAN.search(n) or GENERIC.fullmatch(n):continue
        ids=set(map(int,json.loads(ids).split(",")))
        keep=sorted(local.intersection(ids))
        if keep:memberships.append([n,osm_id(uri),len(ids),keep])
    return {"date":date,"license":"ODbL-1.0","attribution":"© OpenStreetMap contributors","endpoint":SOURCE,
        "wayRelations":sorted(memberships),
        "ganWays":sorted(set(osm_id(x) for x in ways.splitlines()[1:] if x)),
        "relations":[[n,r,sorted(v)] for (n,r),v in sorted(rels.items())]}
def eligible(row):
    return row[3] not in {"military","tourism_subway","subway","light_rail","tram","monorail"} and not URBAN.search(row[1])
def decode(text):
    x=y=bits=shift=axis=0; pts=[]
    for c in text:
        v=ord(c)-63; bits|=(v&31)<<shift
        if v>=32: shift+=5;continue
        d=(bits>>1)^-(bits&1); bits=shift=0
        if axis: y+=d; pts.append((x,y))
        else: x+=d
        axis^=1
    if axis or shift: raise ValueError("broken polyline")
    return pts
def delta(d):
    v=(abs(d)<<1)-(d<0); out=[]
    while v>=32: out.append(chr(95+(v&31)));v>>=5
    return "".join(out)+chr(63+v)
def xy2ll(pt):
    x,y=pt
    return (x/GP*360-180,math.degrees(math.atan(math.sinh(math.pi*(1-2*y/GP)))))
def ll2xy(lon,lat):
    return ((lon+180)/360*GP,(1-math.asinh(math.tan(math.radians(lat)))/math.pi)*GP/2)
def segment_index(group,step):
    """Index line segments, including interiors of long, sparsely sampled straights."""
    cells=collections.defaultdict(list)
    for row in group:
        pts=row[-1]
        for (x,y),(u,v) in zip(pts,pts[1:]):
            dx,dy=u-x,v-y
            if dx==dy==0:continue
            edge=(x,y,dx,dy,dx*dx+dy*dy)
            a,b=x//step,y//step
            if (a,b)==(u//step,v//step):
                cells[a,b].append(edge);continue
            n=max(1,math.ceil(max(abs(dx),abs(dy))/step));keys=set()
            for j in range(1,n+1):
                c=(x*n+j*dx)//(step*n);d=(y*n+j*dy)//(step*n)
                keys.update((i,k) for i in range(min(a,c),max(a,c)+1) for k in range(min(b,d),max(b,d)+1))
                a,b=c,d
            for key in keys:cells[key].append(edge)
    return cells
def near_track(x,y,cells,step):
    cx,cy=math.floor(x/step),math.floor(y/step)
    for i in range(cx-1,cx+2):
        for j in range(cy-1,cy+2):
            for a,b,dx,dy,n in cells.get((i,j),()):
                t=max(0,min(1,((x-a)*dx+(y-b)*dy)/n))
                if (x-a-t*dx)**2+(y-b-t*dy)**2<step**2:return True
    return False
def encode(pts):
    x=y=0; out=[]
    for p in pts:
        a,b=(round(t*1e5) for t in xy2ll(p));out.extend((delta(a-x),delta(b-y)));x,y=a,b
    return "".join(out)
def simplify(points,tol=60):
    keep={0,len(points)-1}; stack=[(0,len(points)-1)]
    while stack:
        s,e=stack.pop()
        if e<=s+1: continue
        x,y=points[s]; a,b=points[e]; dx,dy=a-x,b-y; d=dx*dx+dy*dy; best=-1; idx=s
        for j in range(s+1,e):
            vx,vy=points[j][0]-x,points[j][1]-y
            k=max(0,min(1,(vx*dx+vy*dy)/d)) if d else 0
            u=(vx-k*dx)**2+(vy-k*dy)**2
            if u>best:best,idx=u,j
        if d>14000**2 and best<=tol*tol: idx=(s+e)//2
        elif best<=tol*tol: continue
        keep.add(idx);stack.extend(((s,idx),(idx,e)))
    return [points[j] for j in sorted(keep)]
def chains(paths):
    adj=collections.defaultdict(list)
    for i,p in enumerate(paths): adj[p[0]].append(i);adj[p[-1]].append(i)
    used=set()
    def trail(i,start):
        acc=[]
        while i not in used:
            used.add(i); p=paths[i]; p=p if p[0]==start else p[::-1]
            acc.extend(p[1:] if acc else p);start=p[-1]
            if len(adj[start])!=2: break
            i=next((j for j in adj[start] if j not in used),i)
        return acc
    for n,ii in adj.items():
        if len(ii)!=2:
            for i in ii:
                if i not in used: yield trail(i,n)
    for i,p in enumerate(paths):
        if i not in used: yield trail(i,p[0])
def groups(rows):
    # Spatially separate distant namesakes. Cluster labels do not join paths:
    # the renderer receives only chains joined at identical physical vertices.
    cell=16500; clusters=collections.defaultdict(list); parents={}
    def root(t):
        while parents[t]!=t: parents[t]=parents[parents[t]]; t=parents[t]
        return t
    def add(t):
        if t in parents: return
        parents[t]=t
        for x in range(t[0]-1,t[0]+2):
            for y in range(t[1]-1,t[1]+2):
                if (x,y) in parents: parents[root((x,y))]=root(t)
    for row in rows:
        pts=row[-1]; a=tuple(v//cell for v in pts[0]); add(a)
        for x,y in pts[1:]:
            b=x//cell,y//cell; add(b);parents[root(b)]=root(a)
        clusters[a].append(row)
    result=collections.defaultdict(list)
    for t,rs in clusters.items(): result[root(t)].extend(rs)
    return sorted(result.values(),key=lambda g:min(r[0] for r in g))
def region(cx,cy):
    lon,lat=xy2ll(((cx+.5)*262144,(cy+.5)*262144))
    if lon<98:return ("nw","西部") if lat>=33 else ("plateau","青藏高原西南部")
    if lon>=119 and lat>=40:return ("ne","东北")
    if lat>=38:return ("north","北部")
    if lon<108:return ("sw","西南")
    if lon>=116:return ("east","东部沿海")
    return ("central","中南")
def category(name,rows):
    if "联络" in name or "聯絡" in name or "疏解" in name:return "联络线"
    if "高速" in name or "高铁" in name or "客专" in name or any(re.fullmatch(r"\d+",r[2]) and int(r[2])>=250 for r in rows):return "高速铁路"
    if name=="甘泉线" or any(k in name for k in ("货运","货物","疏港","煤运","运煤")) or all(r[3]=="industrial" for r in rows):return "货运及工业铁路"
    if "支线" in name or all(r[3]=="branch" for r in rows):return "支线"
    return "其他铁路"
def generate(members):
    idx=read(DETAIL/"index.json")
    assert idx["zoom"]==7 and idx["extent"]==262144 and idx["license"]=="ODbL-1.0"
    by=collections.defaultdict(list); used=set(); manifest={}; regions={}; total=0
    memberByWay=collections.defaultdict(set);relations=collections.defaultdict(dict)
    for name,rid,upstream,ways in members["wayRelations"]:
        relations[name][rid]=set(ways)
        for way in ways:memberByWay[way].add(name)
    for key,file in sorted(idx["cells"].items()):
        cx,cy=map(int,key.split("/")); raw=(DETAIL/file).read_bytes(); rows=json.loads(raw)
        good=[r for r in rows if eligible(r)]
        if not good:continue
        if len(good)==len(rows): path="data/rail/detail/"+file
        else:
            raw=compact(good); path=f"data/rail/offline-detail/{cx}-{cy}-{h(raw)[:14]}.json"; write(WEB/path,raw)
        reg,label=region(cx,cy); regions[reg]=label
        manifest[key]={"path":path,"bytes":len(raw),"sha256":h(raw),"region":reg}
        for r in good:
            wid,name=r[:2]
            if wid in used:continue
            used.add(wid)
            names=set(memberByWay.get(wid,()))
            if name and re.search("[一-鿿]",name) and not GENERIC.fullmatch(name):names.add(name)
            if wid not in ganways:names.discard("甘泉线")
            if not names or r[4] in {"crossover","yard","siding"}: continue
            pts=[(cx*262144+x,cy*262144+y) for x,y in decode(r[9])]
            # Way 1500307749 has an unusually long straight between adjacent
            # OSM nodes 118 and 119 (zero-based). Preserve the exact projected
            # segment in both map scales without relaxing the journey gap test.
            if wid == 1500307749 and len(pts)==188:
                a,b = pts[118:120]
                if a==(96*262144+4891,48*262144+144754) and b==(96*262144+29514,48*262144+117727):
                    pts[119:119]=[tuple(round(x+(y-x)*j/3) for x,y in zip(a,b)) for j in (1,2)]
            if len(pts)>1:
                for title in names:by[title].append((wid,title,r[2],r[3],pts))
    rels=collections.defaultdict(list)
    for n,r,st in members["relations"]:rels[n].append((r,st))
    # This relation describes a structure on the Beijing–Shanghai line, not a
    # second railway. Keep its physical ways in their parent and in fine detail.
    bridge=relations.get("丹昆特大桥",{}).get(8663896,set())
    main=relations.get("京沪高铁",{}).get(356778,set())
    if bridge and bridge<=main:
        other=[r for r in by.get("丹昆特大桥",()) if r[0] not in bridge]
        if other:by["丹昆特大桥"]=other
        else:by.pop("丹昆特大桥",None)
    def stops(n,grp):
        # Source membership establishes the association. The distance test
        # only rejects wrong corridors/namesakes; it never adds a candidate.
        if n not in rels:return [],[],[],"unrecorded"
        step=2500;cells=segment_index(grp,step)
        found={}
        for rid,sr in rels[n]:
            keep=[]
            for pos,oid,kind,name,lat,lon in sr:
                x,y=ll2xy(lon,lat)
                if near_track(x,y,cells,step):keep.append([oid,name,lat,lon,kind,pos])
            if keep:found[rid]=keep
        if n=="甘泉线":
            # The last member (310) is the connecting station back at the
            # southern end, not a succeeding stop after Ganqimaodu.
            allst=found.get(GAN,[])
            seq=[s for s in allst if 0<=s[5]<=18]
            assert [s[5] for s in seq]==list(range(19)) and seq[-1][0]==4072951317
            return seq,[s for s in allst if s[0]==4071020924],[GAN],"relation-order"
        seen=set(); out=[]
        for rid in sorted(found):
            for row in found[rid]:
                if row[0] not in seen: seen.add(row[0]);out.append(row)
        # An arbitrary ordering inside an OSM infrastructure relation is not
        # a public timetable. Most lines deliberately show membership only.
        return out,[],sorted(found),"members" if out else "unrecorded"
    buckets=[{} for _ in range(BUCKETS)]; listing=[]; reverse=collections.defaultdict(list); pin_index={}; coarse=[]
    for name,rawrows in sorted(by.items()):
        sets=groups(rawrows)
        if len(sets)>1 and relations[name]:
            owned=[{r[0] for r in rows} for rows in sets]
            parents=list(range(len(sets)))
            def parent(i):
                while i!=parents[i]:i=parents[i]
                return i
            for ids in relations[name].values():
                hits=[i for i,group in enumerate(owned) if not ids.isdisjoint(group)]
                for j in hits[1:]:parents[parent(j)]=parent(hits[0])
            merged=collections.defaultdict(list)
            for i,g in enumerate(sets):merged[parent(i)].extend(g)
            sets=list(merged.values())
        for group in sets:
            group.sort(); coords=[p for row in group for p in row[-1]]
            bounds=[min(p[0] for p in coords),min(p[1] for p in coords),max(p[0] for p in coords),max(p[1] for p in coords)]
            sw=xy2ll((bounds[0],bounds[3])); ne=xy2ll((bounds[2],bounds[1]))
            box=[round(sw[1],5),round(sw[0],5),round(ne[1],5),round(ne[0],5)]
            ident=name if len(sets)==1 else f"{name}·{group[0][0]}"
            st,links,src,order=stops(name,group)
            drawn=list(chains([r[-1] for r in group]))
            parts=[encode(simplify(p)) for p in drawn]
            small=[]
            for p in drawn:
                if max(max(v[0] for v in p)-min(v[0] for v in p),max(v[1] for v in p)-min(v[1] for v in p))>=6000:
                    small.append(encode(simplify(p,600)))
            if small: coarse.append([ident,small])
            b=int(h(ident.encode())[:6],16)%BUCKETS
            wayids={r[0] for r in group}
            wayrels=[rid for rid,ways in relations[name].items() if not wayids.isdisjoint(ways)]
            buckets[b][ident]={"parts":parts,"stops":st,"connections":links,"relations":sorted(set(src+wayrels)),"order":order}
            for s in st+links:
                if ident not in reverse[s[1]]:reverse[s[1]].append(ident)
                entry=pin_index.setdefault(s[0], [*s[:5],[]])
                if ident not in entry[-1]: entry[-1].append(ident)
            listing.append([ident,name,category(name,group),b,box,len(st),len(group)])
            total+=len(group)
    for i,g in enumerate(buckets):write(BASE/f"shape-{i:02}.json",compact(g))
    pins=[pin_index[k] for k in sorted(pin_index)]
    version="cn1-"+h(compact([listing,[h(compact(g)) for g in buckets],pins,coarse,manifest]))[:14]
    write(BASE/"pins.json",compact(pins));write(BASE/"coarse.json",compact(coarse))
    attrib="© OpenStreetMap contributors · ODbL 1.0"
    write(BASE/"catalog.json",compact({"schema":1,"version":version,"geometryDate":idx["geometryDate"],"memberReadDate":members["date"],"attribution":attrib,
        "lines":listing,"stations":reverse,"aliases":{"甘泉铁路":"甘泉线","京沪高速线":"京沪高铁","京沪高速铁路":"京沪高铁"},"buckets":BUCKETS}))
    write(BASE/"packs.json",compact({"schema":1,"version":version,"zoom":7,"extent":262144,"cells":manifest,"regions":regions,"geometryDate":idx["geometryDate"],
        **revision_info(BASE, version),
        "source":idx["source"],"tagSource":idx["tagSource"],"inputSHA256":idx["inputSHA256"],"license":"ODbL-1.0","licenseURL":"https://opendatacommons.org/licenses/odbl/1-0/",
        "attribution":attrib,"attributionURL":"https://www.openstreetmap.org/copyright","layers":["rail"]}))
    extras=[]
    for key,title,file in [("metro","城市轨道简图","china-metro-overview.json"),("stations","站台、站区与通道","station-layouts.json")]:
        raw=(WEB/"data"/file).read_bytes();meta=json.loads(raw)
        extras.append({"id":key,"title":title,"path":"data/"+file,"bytes":len(raw),"sha256":h(raw),
            "date":meta.get("date") or meta["fetchedAt"],"attribution":attrib,"license":"ODbL-1.0"})
    for ed in read(WEB/"data/timetable-editions.json"):
        assert re.fullmatch(r"[0-9a-f]{40}",ed["commit"])
        extras.append({"id":"timetable","title":"历史车次 "+ed["day"],"date":ed["day"],"bytes":ed["bytes"],"sha256":ed["sha256"],
            "url":"https://raw.githubusercontent.com/undef-i/CRTransfer/"+ed["commit"]+"/data/rdat.json",
            "attribution":"CRTransfer · 使用上游原版快照，非本包的 ODbL 数据"})
    write(BASE/"extras.json",compact({"schema":1,"separateFrom":"rail","packages":extras}))
    write(BASE/"version.js",("self.railOfflineEdition="+json.dumps(version)+";\n").encode())
    print(version,len(listing),"corridors;",total,"named ways;",len(used),"detail ways;",len(reverse),"station names;",sum(s[5]>0 for s in listing),"with members;",sum(x["bytes"] for x in manifest.values()),"detail bytes")
if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("--refresh-members",action="store_true");p.add_argument("--members-tsv",type=Path);p.add_argument("--gan-ways-tsv",type=Path);p.add_argument("--relation-ways-tsv",type=Path);args=p.parse_args()
    if args.refresh_members or args.members_tsv:
        t=args.members_tsv.read_text() if args.members_tsv else fetch(QUERY)
        w=args.gan_ways_tsv.read_text() if args.gan_ways_tsv else fetch(GAN_WAYS)
        network=args.relation_ways_tsv.read_text() if args.relation_ways_tsv else fetch(REL_WAYS)
        write(FROZEN,compact(freeze(t,w,network,datetime.date.today().isoformat())))
    frozen=read(FROZEN);ganways=set(frozen["ganWays"]);generate(frozen)
