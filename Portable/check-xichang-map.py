"""Validate the measured portion of two original GTFS curves against archived OSM main tracks.
Inputs: a directory of public extracts and the r5 public corridor bank. No ticket input or network.
Python 3, numpy, scipy. Print a reproducible manifest; reject missing dates, changed geometry or gaps.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import numpy as np
from scipy.spatial import cKDTree

SCALE=np.array([111195,111195*math.cos(math.radians(39.82))])
PINS=np.array([[39.893670,116.315103],[39.894516,116.214396],[39.830289,116.164995],
               [39.764931,116.170501],[39.739821,116.150645]])
BANK="21b240c6b6691b0c1776151b7d52e5853a7770f36d01499b0e843bba9b96008a"
SIG="1aa61d0435659299c7f5879457c3a67c505560bc696ba49238f7d46c5c4d2faa"
DATES=["2024-11-01","2025-01-01","2025-04-01","2025-07-01","2025-10-01",
       "2026-01-01","2026-04-01","2026-07-01","2026-10-01","2026-11-01"]
def sha(raw):return hashlib.sha256(raw).hexdigest()
def decode(s):
    numbers=[];n=shift=0
    for c in s:
        v=ord(c)-63;n|=(v&31)<<shift
        if v<32:numbers.append(~(n>>1) if n&1 else n>>1);shift=n=0
        else:shift+=5
    assert not shift and len(numbers)%2==0
    return np.cumsum(np.array(numbers).reshape(-1,2)[:,::-1],axis=0)*1e-5
def samples(points,step):
    p=np.asarray(points)*SCALE;ds=np.r_[0,np.linalg.norm(np.diff(p,axis=0),axis=1).cumsum()]
    at=np.r_[np.arange(0,ds[-1],step),ds[-1]]
    return at,np.column_stack([np.interp(at,ds,p[:,i]) for i in (0,1)])
def main(root,bankfile):
    buf=bankfile.read_bytes();assert sha(buf)==BANK
    bank=json.loads(buf);refs=bank["pairs"]["北京西\x1f保定"][SIG];assert refs==[-9,1]
    assert bank["pairs"]["保定\x1f北京西"]=={"5fd78bddf53306c92dee2ff595ede75ffa11b59c1879311c9f225491902d93fa":[-1,9]}
    shapes=[]
    for ref in refs:
        v=decode(bank["shapes"][abs(ref)-1]);v=v if ref>0 else v[::-1]
        at,xy=samples(v,20);dist,idx=cKDTree(xy).query(PINS*SCALE)
        assert np.all(np.diff(idx)>0) and max(dist)<90 and np.max(np.abs(at[idx]/1000-[0,9,19,28,31]))<0.5
        shapes.append(xy[:idx[-1]+1])
    report={"bankSHA256":BANK,"geometrySource":"China Railway GTFS, Jeremy Gao; original kind 1",
            "mapSource":"© OpenStreetMap contributors, ODbL; historical Overpass API",
            "api":"https://maps.mail.ru/osm/tools/overpass/api/interpreter",
            "filters":{"西长线":[39.70,116.08,39.93,116.34],"京广线":[39.731,116.138,39.789,116.191]},
            "stationOrderSource":"https://cnrail.geogv.org/api/feature/a8b2f2e4ad154f9a89caf7997995d61f?locale=zhcn",
            "shapeSampleMetres":20,"mapSampleMetres":8,"dates":{}}
    for date in DATES:
        yr=date[2:4]
        files=([root/f"{part}-nov{yr}-meta.json" for part in ["west","south"]]
               if date in (DATES[0],DATES[-1]) else [root/f"west-quarter-{date}.json"])
        ways=[];hashes={};ids=set()
        for f in files:
            b=f.read_bytes();hashes[f.name]=sha(b);o=json.loads(b)
            assert o["version"]==.6 and not o.get("remark") and o["elements"]
            for e in o["elements"]:
                t=e["tags"]
                assert e["type"]=="way" and e["timestamp"]<=date+"T00:00:00Z"
                if t.get("railway")!="rail" or t.get("usage")!="main" or t.get("service"):continue
                if t.get("name") not in {"西长线","京广线","京广铁路"}:continue
                assert e["id"] not in ids;ids.add(e["id"])
                ways.append(samples([(v["lat"],v["lon"]) for v in e["geometry"]],8)[1])
        assert len(ways)>100
        tree=cKDTree(np.concatenate(ways))
        maximum=max(float(np.max(tree.query(v)[0])) for v in shapes)
        assert maximum<=75,(date,maximum)
        report["dates"][date]={"ways":len(ways),"maxSampleDistanceMetres":round(maximum,2),"files":hashes}
    return report
if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__);cli.add_argument("maps",type=Path);cli.add_argument("bank",type=Path)
    cli.add_argument("--receipt",type=Path)
    a=cli.parse_args();text=json.dumps(main(a.maps,a.bank),ensure_ascii=False,indent=2,sort_keys=True)
    if a.receipt:
        with a.receipt.open("x") as f:f.write(text+"\n")
    else:print(text)
