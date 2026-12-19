"""Build label geometry from the cited, versioned inputs. Run at repository root with shapely 2."""
import json, re, sys, math, hashlib, html
from pathlib import Path
from shapely.geometry import shape, Point, Polygon, box, LineString
from shapely.ops import polylabel
from shapely import union_all

folder=Path(sys.argv[1])
def data(file):
    return json.loads((folder/file).read_bytes())['features']

def dms(text):
    assert len(text)==6 and int(text[2:4])<60 and int(text[4:])<=60
    return round(int(text[:2])+int(text[2:4])/60+int(text[4:])/3600,6)

def parts(g):
    return list(g.geoms) if hasattr(g,'geoms') else [g]

def label(kind, name, x,y, lo,hi, code=''):
    labels.append(dict(kind=kind,name=name,x=round(x,6),y=round(y,6),lo=lo,hi=hi,code=code))

def line(kind,coords):
    for i in range(0,len(coords)-1,96):
        chunk=[[round(x,4),round(y,4)] for x,y in coords[i:i+97]]
        if len(chunk)>1:
            lines.append(dict(kind=kind,points=chunk))
labels,lines=[],[]
cn=json.loads(Path('Web/data/card-contours.json').read_bytes())
assert cn['edition']=='tdt-2026-10-route-1'
for key,kind in [('settled','border'),('undelimited','pending'),('provinceLines','province')]:
    for row in cn[key]:
        line(kind,[(lon,lat) for lat,lon in row['points']])
for v in cn['provinces']:
    name=v['name']
    label('admin',name,v['lon'],v['lat'],6 if name.startswith(('香港','澳门')) else 4 if name.startswith(('台湾','西藏','新疆','内蒙古')) else 5,10)
# China land segments are exclusively from the Tianditu outline. Omit UN
# intermediate edges of the same sectors, including alternate coded sides.
assert len(data('arc0.json'))==320
for f in data('arc0.json'):
    k=f['properties']['ISO3CD']
    assert 'CHN' not in k
    if k in ('BTN_XXX','IND_XX1','IND_XX2','IND_XX3','IND_XX4','XXX_XX1','XXX_XX2'):continue
    for g in parts(shape(f['geometry'])):
        line('border' if f['properties']['BDYTYP']==1 else 'separation',list(g.coords))
s=(folder/'unzh.raw').read_text().split('id="CHN_Overview"')[1].split('class="tab-pane')[0]
rows=[re.findall('<td>(.*?)</td>',r) for r in s.split('</tr>')]
names={r[11]:html.unescape(r[8]).strip() for r in rows if len(r)>11}
# Common Chinese short names for the cartographic labels.
names.update(USA='美国',GBR='英国',RUS='俄罗斯',IRN='伊朗',PRK='朝鲜',KOR='韩国',VNM='越南',LAO='老挝',ARE='阿联酋',SYR='叙利亚',TZA='坦桑尼亚',BOL='玻利维亚',VEN='委内瑞拉',BRN='文莱',MDA='摩尔多瓦',COD='刚果（金）',COG='刚果（布）',VAT='梵蒂冈',PSE='巴勒斯坦',BIH='波黑',FSM='密克罗尼西亚联邦',CZE='捷克',TUR='土耳其')
polys={}
for f in data('arc1.json'):
    iso=f['properties']['ISO3CD']
    polys.setdefault(iso,[]).extend(parts(shape(f['geometry'])))
assert len(polys)==195
for iso,ps in sorted(polys.items()):
    g=max(ps,key=lambda p:p.area).buffer(0)
    g=max(parts(g),key=lambda p:p.area)
    if g.is_empty:raise ValueError(iso)
    anchor=polylabel(g,tolerance=.04)
    lo=1 if g.area>=270 else 2 if g.area>=60 else 3 if g.area>=12 else 4 if g.area>=3 else 5 if g.area>=.5 else 6 if g.area>=.05 else 7
    label('country',names[iso],anchor.x,anchor.y,lo, max(7,lo+3),iso)
# These polygons are for filtering external labels only, never for linework.
regions={f['properties']['ISO3CD']:shape(f['geometry']) for f in data('disputed.json')}
protected=[]
for key in ['xAP','xAC','xSK','xPI','xSI','xSR','xxx']:
    for g in parts(regions[key].buffer(.02).simplify(.007)):
        protected.append([[round(x,5),round(y,5)] for x,y in g.exterior.coords])
for key,name,lo in [('xAP','藏南',4),('xAC','阿克赛钦',5),('xSK','钓鱼岛及其附属岛屿',6),('xPI','西沙群岛',5),('xSI','南沙群岛',5),('xSR','黄岩岛',7)]:
    g=max(parts(regions[key]),key=lambda p:p.area).buffer(0)
    p=polylabel(max(parts(g),key=lambda p:p.area),tolerance=.02)
    label('region',name,p.x,p.y,lo,9)
counts=[0]*6
for row in Path('Scripts/satellite-places.tsv').read_text().splitlines():
    if row.startswith('#'):continue
    b,i,name,lon,lat=row.split()
    counts[int(b)-1]+=1
    assert counts[int(b)-1]==int(i)
    if lon=='-':continue
    x,y=dms(lon),dms(lat)
    assert 91<x<98 and 26<y<30
    if not regions['xAP'].buffer(.02).covers(Point(x,y)):
        print('near gazetteer margin',name,x,y)
        protected.append([[round(a,5),round(b,5)] for a,b in Point(x,y).buffer(.025,quad_segs=4).exterior.coords])
    label('place',name,x,y,7 if name in ('乌间岭','梅楚卡','查库','达东','米培','打陇宗','古里','塔克新') else 8 if name.endswith(('日','峰','山口','山坡')) else 7,24,b+'-'+i)
assert counts==[6,15,11,30,27,23]
print('country anchors',[(l['name'],l['x'],l['y']) for l in labels if l['code'] in ['CHN','USA','RUS','FRA','IND','JPN','VAT','PSE']])
print('lines',len(lines),'labels',len(labels),'points',sum(l['kind']=='place' for l in labels))
# Low-resolution exclusion for external admin labels. Never used for drawing.
adminMask=[]
for v in cn['provinces']:
    for ring in v['rings']:
        if len(ring)<4:continue
        g=Polygon([[x,y] for y,x in ring]).buffer(0)
        if g.area>.002:adminMask.append(g)
admin=[[[round(x,4),round(y,4)] for x,y in g.exterior.coords] for g in parts(union_all(adminMask).simplify(.04)) if g.area>.002]
out=json.dumps(dict(admin=admin,edition='2026-12-20',lines=lines,labels=labels,protected=protected),ensure_ascii=False,separators=(',',':'),allow_nan=False)
for f in ['Web/satellite-labels/context.json','Sources/RailwayAtlas/Resources/satellite-context.json']:
    Path(f).write_text(out+'\n')
print('inputs', {n:hashlib.sha256((folder/n).read_bytes()).hexdigest() for n in ['arc0.json','arc1.json','disputed.json','unzh.raw']})
