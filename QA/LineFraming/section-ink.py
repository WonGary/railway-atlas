"""核对连续三张屏幕图：正常、只隐藏全线高亮轨迹、恢复。站标和文字始终保留。"""
import hashlib, json, math, sys
from pathlib import Path
import numpy as np
from PIL import Image

def ink(a,b,c):
    a,b,c=(np.asarray(x,dtype=np.int16) for x in (a,b,c))
    diff=lambda x,y:np.abs(x-y).max(axis=2)
    return (diff(a,b)>=35)&(diff(c,b)>=35)&(diff(a,c)<=8)

def trace(mask,points,rings):
    points=np.array(points,dtype=float)
    distances=np.sqrt(np.sum(np.diff(points,axis=0)**2,axis=1))
    lengths=np.r_[0,np.cumsum(distances)]
    pos=np.arange(.5,lengths[-1],1.)
    if not len(pos):return {"outside":0,"supported":0,"run":0,"gap":0,"visible":False}
    xy=np.array([np.interp(pos,lengths,points[:,j]) for j in range(2)]).T
    valid=np.ones(len(pos),dtype=bool)
    for x,y,r,*size in rings:
        pen=size[0] if size else 2.5
        valid &= np.hypot(xy[:,0]-x,xy[:,1]-y)>r+pen/2+1
    h,w=mask.shape; on=np.zeros(len(pos),dtype=bool)
    for dx,dy in [(x,y) for x in range(-2,3) for y in range(-2,3) if x*x+y*y<=5]:
        xx=np.rint(xy[:,0]+dx).astype(int);yy=np.rint(xy[:,1]+dy).astype(int)
        inside=(xx>=0)&(xx<w)&(yy>=0)&(yy<h)
        on[inside]|=mask[yy[inside],xx[inside]]
    def longest(v):
        edges=np.flatnonzero(np.diff(np.r_[False,v,False]));return int(max(edges[1::2]-edges[::2],default=0))
    count=int(valid.sum());supported=int((valid&on).sum());gap=longest(valid&~on);run=longest(valid&on)
    return {"outside":count,"supported":supported,"run":run,"gap":gap,
            "visible":bool(count and supported/count>=.95 and gap<=6 and run>=6)}

def controls():
    blank=np.zeros((64,160,3),dtype=np.uint8);track=blank.copy();track[30:33,10:150]=[225,100,22]
    path=[[10,31],[149,31]];rings=[[10,31,4.7],[149,31,4.7]]
    score=lambda a,b,c:trace(ink(a,b,c),path,rings)["visible"]
    assert score(track,blank,track) and not score(track,track,track)
    cut=track.copy();cut[:,72:91]=0
    assert not score(cut,blank,cut) and not score(track,blank,blank)
    assert not score(np.roll(track,8,axis=0),blank,np.roll(track,8,axis=0))
    assert not trace(ink(track,blank,track),[[72,31],[79,31]],[[72,31,4.7],[79,31,4.7]])["visible"]

def verdict(folder,row,f):
    a=[]
    for suffix,digest in zip([".png","-control.png","-restored.png"],f["hashes"]):
        p=folder/(f["prefix"]+suffix);assert hashlib.sha256(p.read_bytes()).hexdigest()==digest
        with Image.open(p) as im:a.append(np.asarray(im.convert("RGB")))
    mask=ink(*a);rings=f["screenRings"]
    shift=max(math.dist(r[:2],p) for r,p in zip(rings,f["pins"])) if all(r is not None for r in rings) else math.inf
    area=float(mask.mean());timed=(f["saved"]<=5000 if f["name"]=="five" else f["at"]>=12000)
    stable=f["stable"]
    if (after:=f.get("afterMark")):
        stable=(abs(f["zoom"]-after["zoom"])<1e-8 and math.dist(f["center"],after["center"])<=1e-8
                and abs(f["panelTop"]-after["panelTop"])<=.1 and f["focusPaths"]==after["focusPaths"]
                and all(len(f[k])==len(after[k]) and all(np.allclose(x,y,rtol=0,atol=.1) for x,y in zip(f[k],after[k])) for k in ["pins","screenRings"]))
    reliable=stable and f["trusted"] and f["geometryMatches"] and f["selected"]==row["title"] and shift<=2.5 and timed and 0<area<.12
    sections=[trace(mask,pts,rings) for pts in f["sections"]] if all(r is not None for r in rings) else []
    pairs=[math.dist(a[:2],b[:2]) for a,b in zip(rings,rings[1:]) if a and b]
    return {"when":f["name"],"captureMs":round(f["saved"]),"panelHeight":round(f["panelHeight"],1),"zoom":round(f["zoom"],3),
            "minPinDistance":round(min(pairs),1) if pairs else None,"maxRingProjectionError":round(shift,2) if math.isfinite(shift) else None,
            "stable":stable,"differingPixels":int(mask.sum()),"differingArea":round(area,5),"sameGeometry":f["geometryMatches"],
            "reliable":bool(reliable),"visible":sum(x["visible"] for x in sections) if reliable else None,
            "data":f["overview"]["sections"],"total":f["overview"]["totalSections"],"strokes":sections}

if __name__=="__main__":
    import argparse
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument("--name",default="像素核查.json")
    parser.add_argument("folders",nargs="*");args=parser.parse_args()
    assert Path(args.name).name==args.name
    controls()
    for name in args.folders:
        folder=Path(name);data=json.loads((folder/"frames.json").read_text())
        rows=[]
        for row in data["rows"]:
            result={"id":row["id"],"width":row["width"],"title":row["title"],"missing":row["missing"],
                    "error":row.get("error"),"listToggle":row.get("toggleRoundTrip"),"desktop":row.get("desktopUnchanged"),
                    "frames":[verdict(folder,row,f) for f in row["frames"]]}
            rows.append(result);print(folder.name,row["width"],row["title"],
              [(f["visible"],f["data"],f["minPinDistance"],f["maxRingProjectionError"],f["captureMs"]) for f in result["frames"]],row.get("error",""))
        with (folder/args.name).open("x",encoding="utf-8") as fp:json.dump(rows,fp,ensure_ascii=False,indent=2);fp.write("\n")
