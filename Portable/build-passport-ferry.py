"""Build a public, date-limited rail-ferry witness. No passport or account inputs."""
import argparse
import csv
import datetime as dt
import gzip
import hashlib
import importlib.util
import io
import json
import math
import re
from pathlib import Path
import numpy as np
from scipy.spatial import cKDTree

def module(name):
    spec=importlib.util.spec_from_file_location(name,Path(__file__).with_name(name+".py"))
    m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
    return m

cal=module("build-passport-calendar")
geometry=module("build-passport-mapped-lines")
llt=module("import-lulu-topology")
commits=["8a31f11fcc5a2a5140029828bc518c8f2f5767e5","d7b41e14f7884d9fb9667440894e3b1b6abe1b27"]
blobs=[("ace34c83a5aa4a72d4c29269a4e4ae7439420e23","35a9474005a25a192ef125f66a9d3117af36a4f6"),
       ("9e8a253bf8e3dac5213564b7adaa0416bb9711b6","838c97ee83348933204953af970f1f4245db59a2")]
days=["2026-03-20","2026-03-28"]
scale=np.array([111195,111195*math.cos(math.radians(20.16))])
pair=["湛江西","海口"]
pin=[[21.245635,110.283847],[20.92138,110.041385],[20.348252,110.140906],[20.029387,110.157533]]

def sha(raw):return hashlib.sha256(raw).hexdigest()
def raw_cr(folder,m,name,blob):
    f=name+".json";raw=gzip.decompress((folder/(f+".gz")).read_bytes())
    record=m["files"][f]
    assert record["bytes"]==len(raw) and record["sha256"]==sha(raw)
    assert hashlib.sha1(f"blob {len(raw)}\0".encode()+raw).hexdigest()==record["gitBlob"]==blob
    return json.loads(raw)
def decoded(encoded):
    values=[];v=shift=0
    for c in encoded:
        n=ord(c)-63; assert 0<=n<=63 and shift<=30
        v|=(n&31)<<shift
        if n&32:shift+=5
        else:values.append(-(v//2)-1 if v&1 else v//2);v=shift=0
    assert shift==0 and len(values)%2==0
    return (np.cumsum(np.array(values).reshape(-1,2)[:,::-1],axis=0)*1e-5).tolist()
def selected_tags(tags):
    name=tags.get("name")
    if name=="西环货线" and tags.get("alt_name:zh")=="海南西环线" and tags.get("ref")=="0721":
        name="海南西环线"
    if name=="东海岛线" and tags.get("old_name")=="东海岛铁路" and tags.get("ref")=="0719":
        name="湛江西客货联络线"
    ref=tags.get("ref")
    # Track IDs, node sequence and geometry must also be unchanged. March's later
    # addition of a line number is not an alignment change.
    if (name,ref) in (("湛海线","0718"),("海南西环线","0721"),("湛江西客货联络线","0719")):ref=None
    return (tags.get("railway"),name,ref,*(tags.get(k) for k in ("service","usage","route","disused","abandoned")))
def geometry_witness(maps,atlas):
    def snapshot(stem):
        result=[]
        for day in ("20260301","20260401"):
            data=json.loads((maps/(stem+"-"+day+".json")).read_bytes())
            assert data.get("version")==0.6 and not data.get("remark")
            vals={}
            for e in data["elements"]:
                assert e["type"]=="way" and len(e["nodes"])==len(e["geometry"])>=2
                assert e["timestamp"].replace("-","")[:8]<=day and e["id"] not in vals
                vals[e["id"]]=(selected_tags(e["tags"]),e["nodes"],[(p["lat"],p["lon"]) for p in e["geometry"]])
            result.append(vals)
        common={k:v for k,v in result[0].items() if result[1].get(k)==v}
        if not common:raise ValueError("no unchanged ways: "+stem)
        return common
    ferry=snapshot("ferry")
    assert set(ferry)=={25172513}
    tags,nodes,water=ferry[25172513]
    assert tags[0]=="ferry" and tags[1]=="粤海轮渡线" and tags[5]=="ferry" and len(water)==38
    north=snapshot("north-port");south=snapshot("south-port")
    assert any(nodes[0] in x[1] for x in north.values()) and any(nodes[-1] in x[1] for x in south.values())
    main=snapshot("zhanhai")
    assert all(x[0][0]=="rail" and x[0][1]=="湛海线" and x[0][3:5]==(None,"main") for x in main.values())
    middle=snapshot("mid-rail")
    middle={k:v for k,v in middle.items() if v[0][0]=="rail" and v[0][1]=="湛海线" and v[0][3:5]==(None,"main")}
    ways={**main,**middle,**snapshot("zhanjiang-west"),**snapshot("station-link"),**north,**south,**ferry}
    # Use only the connected component that actually touches the rail-ferry docks.
    graph={}
    for _,nn,_ in ways.values():
        for a,b in zip(nn,nn[1:]):
            graph.setdefault(a,set()).add(b);graph.setdefault(b,set()).add(a)
    component={nodes[0]};todo=list(component)
    while todo:
        neighbours=graph[todo.pop()]-component;component.update(neighbours);todo.extend(neighbours)
    assert nodes[-1] in component
    def points(items):
        return np.asarray([p for t,n,v in items if n[0] in component for p in geometry.samples(v,18)])*scale
    land=cKDTree(points([v for k,v in ways.items() if k!=25172513]))
    sea=cKDTree(np.asarray(list(geometry.samples(water,18)))*scale)
    idx_raw=(atlas/"index.json").read_bytes();ix=json.loads(idx_raw)
    assert sha(idx_raw)=="8fa0c1c7d37023a31ae0aa2d7cdd6f1a477a125e7d95ff2af08ec23b6f39da11"
    curves=set()
    for filename in ix["groups"].values():
        group=json.loads((atlas/filename).read_bytes())
        for rows in group["trains"].values():
            for row in rows:
                for (a,b),j in zip(zip(row["s"],row["s"][1:]),row["p"]):
                    if [ix["names"][a[0]],ix["names"][b[0]]]==pair and 0<=j<len(group["paths"]):
                        curves.add(group["paths"][j])
    accepted=[]
    for encoded in sorted(curves):
        track=decoded(encoded);pins=[geometry.projections(track,p) for p in pin]
        if pins[0][0]>120 or pins[-1][0]>120 or max(s[0] for s in pins)>120:continue
        assert all(a[1]<b[1] for a,b in zip(pins,pins[1:]))
        first,last=[geometry.projections(track,p) for p in (water[0],water[-1])]
        assert max(first[0],last[0])<25
        sea_part=geometry.clip(track,first[1:],last[1:])
        sea_samples=np.asarray(list(geometry.samples(sea_part,25)))*scale
        dist=max(sea.query(sea_samples)[0].max(),cKDTree(sea_samples).query(np.asarray(list(geometry.samples(water,25)))*scale)[0].max())
        assert dist<=65,dist
        approach=geometry.clip(track,(0,track[0]),first[1:])
        exit=geometry.clip(track,last[1:],(len(track)-1,track[-1]))
        land_samples=np.asarray([p for line in (approach,exit) for p in geometry.samples(line,30)])*scale
        lateral=land.query(land_samples)[0]
        if lateral.max()>150:raise ValueError(f"land not corroborated: {lateral.max():.0f}m at {land_samples[lateral.argmax()]/scale}")
        coords=approach+water+exit
        # Long simplified GTFS segments are valid only after the independent
        # 30-metre samples above follow the connected land railway throughout.
        assert all(geometry.distance(a,b)<33000 for a,b in zip(coords,coords[1:]))
        accepted.append([[round(a*1e7),round(b*1e7)] for a,b in coords])
        print("verified rail/ferry distances (m)",round(lateral.max()),round(dist),"docks",round(first[0]),round(last[0]))
    assert len(accepted)==1
    return accepted[0]

def ferry_schedule(calendars,crfolders,routing):
    archive=llt.convert(routing)["routing"]
    key="240000Z5010I"
    service,=[r for r in archive["routes"] if r["id"]==key]
    lines={l["id"]:l for l in archive["lines"]}
    sig=[(p["from"],lines[p["lineID"]]["name"]) for p in service["parts"]]
    assert sig[-3:]==[("湛江西","湛海线"),("海安南","粤海轮渡"),("海口","海南西环线")]
    stations={}
    for name,code,*_ in csv.reader(io.StringIO(cal.read(calendars,"station.min.csv"))):
        stations.setdefault(code,set()).add(name)
    stations={c:next(iter(v)) for c,v in stations.items() if len(v)==1}
    calendar=None
    for block in cal.read(calendars,"cr260126.min.csv").replace("\r\n","\n").strip().split("\n\n"):
        rows=list(csv.reader(io.StringIO(block)))
        hs=[v for v in rows if v and re.fullmatch("[a-zA-Z0-9]{12}",v[0])]
        uses=[v for v in hs if len(v)>1 and v[0]==key and "Z501" in cal.names(v)]
        if not uses:continue
        assert len(uses)==1 and calendar is None
        h=uses[0];days_on=cal.calendar(h[2] if len(h)>2 else "",cal.calday("260126"),cal.calday("260415"))
        calendar=cal.timetable([v for v in rows if v not in hs],stations)
    assert calendar
    for folder,expected,day,bb in zip(crfolders,commits,days,blobs):
        meta=json.loads((folder/"source.json").read_bytes())
        assert meta["commit"]==expected and meta["edition"]==day
        tables=raw_cr(folder,meta,"rdat",bb[0])["t"];routes=raw_cr(folder,meta,"rts",bb[1])
        sels=[t for t in tables if {"Z501","Z504"}.intersection(t["tn"].split("/"))]
        assert len(sels)==1 and sels[0]["tn"]=="Z501/Z504"
        calls=sels[0]["s"]
        assert [[c["n"],c["a"] if i else None,c["d"] if i<len(calls)-1 else None] for i,c in enumerate(calls)]==calendar
        lookup={l["i"]:l for l in routes["l"]}
        candidates=[r for r in routes["r"] if {"Z501","Z504"}.intersection(r["c"].split("/"))]
        assert len(candidates)==1 and candidates[0]["c"]=="Z501/Z504"
        assert [(v["n"],lookup[v["l"]]["n"]) for v in candidates[0]["s"]]==sig and candidates[0]["e"]==service["end"]
        for p in candidates[0]["s"][-3:-1]:
            k=p["l"]
            assert [(s["n"],s["t"],s["d"]) for s in lookup[k]["s"]]==[(s["name"],s["code"],s["kilometre"]) for s in lines[k]["stations"]]
        i,=[i for i,c in enumerate(calls[:-1]) if [c["n"],calls[i+1]["n"]]==pair]
        assert (calls[i]["d"],calls[i+1]["a"],calls[i+1]["km"]-calls[i]["km"])==(2882,3295,306)
    lo,hi=map(dt.date.fromisoformat,days);dates=[]
    for off in range((hi-lo).days+1):
        d=lo+dt.timedelta(days=off)
        if days_on[(d-cal.calday("260126")).days]=="1":dates.append(d.isoformat())
    assert dates
    return dict(key=key,aliases=["Z501","Z504"],fromStation=pair[0],toStation=pair[1],
                departure=2882,arrival=3295,originDays=dates,operatingKm=306)

if __name__=="__main__":
    a=argparse.ArgumentParser(description=__doc__)
    for k in ["maps","atlas","calendars","march20","march28","lulu","output"]:a.add_argument(k,type=Path)
    o=a.parse_args()
    schedule=ferry_schedule(o.calendars,[o.march20,o.march28],o.lulu)
    out=dict(version=1,track=geometry_witness(o.maps,o.atlas),service=schedule,
             sources=commits,osmWay=25172513,osmVersion=21,attribution="© OpenStreetMap contributors (ODbL); Chinese Railway GTFS, Jeremy Gao (CC BY 4.0)")
    with o.output.open("x") as f:json.dump(out,f,ensure_ascii=False,sort_keys=True,separators=(",",":"))
    print("mapped rail ferry",len(out["track"]),"vertices",len(schedule["originDays"]),"origin days",sha(o.output.read_bytes()))
