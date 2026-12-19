"""Independent known-positive way chain, parallel routes and other fail-closed cases."""
import importlib.util
import json
import sys
from pathlib import Path

base=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(base/"Scripts"))
from shared_track_sections import SharedSections

spec=importlib.util.spec_from_file_location("overview",base/"Scripts/build-line-overviews.py")
g=importlib.util.module_from_spec(spec);spec.loader.exec_module(g)
p=base/"Web/station-directory"
national=json.loads((p/"national.js").read_text().split(" = ",1)[1].rstrip(";\n "))
stops=dict(national["lines"])
ix=g.read(p/"overviews/index.json")["files"]
ss=SharedSections(g,base/"Web/data/rail/detail",national)
def real(t,i):
    row=g.read(p/"overviews"/ix[t])[t]
    return ss.resolve(t,stops[t],row["pins"],i)

arshan=[1125654114,1125654111,302086452,215855472,899265758,899265759,211095989]
result,_=real("伊阿线",9)
assert result and result[1]["ways"]==arshan
assert abs(result[1]["metres"]-17000)<500
assert real("津霸线",0)[1]=="competing-tracks"
c,_=real("锦承线",26)
assert c and c[1]["tracks"]==["京承"] and c[1]["evidence"]=="shared-station-pair"
xil="锡乌线锡霍段"
old=g.read(p/"overviews"/ix[xil])[xil]
edge=next(e for e in old["edges"] if e[:2]==[1,2])
px,py=next(g.pairs(edge[2],0,0))
assert ss.resolve(xil,stops[xil],old["pins"],0)[1]=="competing-tracks"
x,reason=ss.resolve(xil,stops[xil],old["pins"],0,seam=(None,[py/1e5,px/1e5]))
assert reason=="ok" and x[1]["ways"]==[1462280265,455231831,1437140193]
assert list(g.pairs(x[0],0,0))[-1]==(px,py)

# Real projected coordinates near the equator; each xy unit is about 1.19 m.
ox=oy=g.WORLD//2;scale=40030230/g.WORLD
def w(wid,name,*xy):
    return wid,name,tuple((ox+x,oy+y) for x,y in xy)
ss.at["甲站"]={"甲"};ss.at["乙站"]={"乙"}
left=w(1,"甲线",(0,0),(1000,0),(2000,0))
right=w(2,"乙线",(2000,0),(3000,0),(4000,0))
def trial(ways,ideal=4000*scale,title="甲线"):
    return ss.route(title,"甲站","乙站",(ox,oy),(ox+4000,oy),ideal,550,scale,ways)
assert trial([left,right])[0] is not None
assert trial([left,right,w(3,"乙线",(2000,0),(3000,7),(4000,0))])[1]=="competing-tracks"
assert trial([left,w(2,"乙线",(2002,0),(4000,0))])[0] is None  # a small gap is not a switch
assert trial([left,w(2,"无关线",(2000,0),(4000,0))])[1]=="unrelated-or-unnamed"
assert trial([left,right],ideal=6000)[0] is None
# Parallel independent main tracks both within station snap range, no shared geometry.
assert trial([left,right,w(4,"另一线",(0,35),(1700,35),(4000,35))])[1]=="competing-tracks"
def anchored(ways):
    return ss.route("甲线","甲站","乙站",(ox,oy),(ox+4000,oy),4000*scale,550,scale,ways,known=(True,False))
assert anchored([left,right,w(3,"乙线",(2000,0),(3000,7),(4000,0))])[0] is not None
assert anchored([left,right,w(3,"乙线",(2000,0),(3000,30),(4000,0))])[1]=="competing-tracks"
assert anchored([left,right,w(3,"另一线",(2000,0),(3000,7),(4000,0))])[1]=="competing-tracks"
print("Actual: Arshan, Chengde, Xilinhot exact seam; Tianjin ambiguity rejected. Synthetic: near parallel allowed only with a known seam, actual branch and foreign label rejected.")
