"""Independently check the public Zhengzhoudong station geometry; no passport inputs.

Supply the bounded 2026-03-01 and 2026-04-01 OSM responses and a new receipt.
The dates are the Overpass query parameters; response headers may be identical.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path

DATES = ("2026-03-01", "2026-04-01")
RAW = "e32bc3277e9daf951a4585d6d1ea740904be47259fb2df086edb60191573873d"
BOX = "34.756,113.768,34.764,113.777"
# Three published atlas segments, in travel order. The transverse last edge of
# the first fragment ends at STUB; the next fragment starts at JOINT.
JOINT=(34.75985,113.77203); STUB=(34.75998,113.77397)
BEFORE=(34.77406333333333,113.77109333333334); AFTER=(34.748335,113.77299500000001)

def metres(a,b):
    return 111195*math.hypot(a[0]-b[0],(a[1]-b[1])*math.cos(math.radians((a[0]+b[0])/2)))

def sample(a,b,f):
    return tuple(x+(y-x)*f for x,y in zip(a,b))

def distance_to_edge(p,a,b):
    c=math.cos(math.radians(p[0]))
    dx,dy=(b[1]-a[1])*c,b[0]-a[0]
    den=dx*dx+dy*dy
    t=((p[1]-a[1])*c*dx+(p[0]-a[0])*dy)/den if den else 0
    return metres(p,sample(a,b,min(1,max(0,t))))

def require(ok, msg):
    if not ok: raise ValueError(msg)

def review(files):
    views=[]
    for day,path in zip(DATES,files):
        raw=path.read_bytes()
        require(hashlib.sha256(raw).hexdigest()==RAW,"unexpected source hash")
        doc=json.loads(raw);rows=doc["elements"]
        require(doc["version"]==.6 and not doc.get("remark") and len(rows)==195
                and len({w["id"] for w in rows})==len(rows),"incomplete station map")
        require(all(w["type"]=="way" and w["tags"].get("railway")=="rail" and w["timestamp"]<=day+"T00:00:00Z"
                    and len(w["nodes"])==len(w["geometry"])>=2 for w in rows),"incomplete way")
        views.append({w["id"]:(w["version"],w["nodes"],w["geometry"],w["tags"]) for w in rows})
    require(views[0]==views[1],"source ways differ across query dates")
    ways={i:[(v["lat"],v["lon"]) for v in w[2]] for i,w in views[0].items()}
    selected=353799885;v,nodes,_,tags=views[0][selected]
    require((v,nodes)==(5,[3596045879,3596045867]) and tags.get("gauge")=="1435" and
            tags.get("railway:traffic_mode")=="passenger" and tags.get("layer")=="2",
            "wrong way, track type or level")
    require(ways[selected]==[(34.7622428,113.771834),(34.7581694,113.7721234)],"node coordinates changed")
    coast=[sample(JOINT,p,180/metres(JOINT,p)) for p in [BEFORE,AFTER]]
    def dev(chain):
        test=[]
        for a,b in zip(chain,chain[1:]):
            steps=math.ceil(metres(a,b)/8)
            test.extend(sample(a,b,i/steps) for i in range(steps+1))
        return sorted((max(min(distance_to_edge(pt,u,v) for u,v in zip(way,way[1:])) for pt in test),i)
                      for i,way in ways.items())
    through=dev([coast[0],JOINT,coast[1]])[0];cross=dev([JOINT,STUB])[0]
    require(through[1]==selected and through[0]<=6 and cross[0]>80,"unexpected station footprint")
    return {"provider":"OpenStreetMap contributors, ODbL 1.0","endpoint":"https://maps.mail.ru/osm/tools/overpass/api/interpreter",
            "requests":[{"day":day,"query":f'[out:json][date:"{day}T00:00:00Z"][timeout:14];way[railway=rail]({BOX});out meta geom;',
                         "sha256":RAW,"ways":len(ways)} for day in DATES],
            "gtfsEdition":"2026-11-24","station":"郑州东","way":selected,"wayVersion":v,"nodes":nodes,
            "stubMetres":round(metres(JOINT,STUB),2),"approachAndDepartureMetres":360,
            "throughTrackMaxOffsetMetres":round(through[0],2),"stubBestSingleWayMaxOffsetMetres":round(cross[0],2),
            "scope":"两次有日期的地图请求返回相同内容；仅用于示意站内轨迹，不确定乘车日实际股道。"}

if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    for name in ("march","april","new_receipt"):cli.add_argument(name,type=Path)
    args=cli.parse_args();receipt=review([args.march,args.april])
    with args.new_receipt.open("x",encoding="utf-8") as out:
        json.dump(receipt,out,ensure_ascii=False,indent=2);out.write("\n")
    print(receipt["throughTrackMaxOffsetMetres"],receipt["stubBestSingleWayMaxOffsetMetres"])
