"""Render a self-contained local example. Uses already-downloaded public geography only."""
from pathlib import Path
import argparse,base64,io,hashlib,json,math,subprocess,zipfile
from PIL import Image
from shapely.geometry import box, shape, LineString
import numpy as np

HERE=Path(__file__).resolve().parent
WEB=HERE.parents[2]/'Web'
SOURCE=WEB/'station-directory/major/corridors'
WEST,SOUTH,EAST,NORTH=13,27,92,68
def read(p):return json.loads(p.read_bytes())
def dump(x):return json.dumps(x,ensure_ascii=False,separators=(',',':')).replace('<','\\u003c')
def merc(lat):return math.degrees(math.asinh(math.tan(math.radians(lat))))
def point(a):return [round(a[0],4),round(merc(a[1]),4)]
clip=box(WEST,SOUTH,EAST,NORTH)
def pieces(item):
    if item.is_empty:return
    if hasattr(item,'geoms'):
        for el in item.geoms:yield from pieces(el)
    elif item.geom_type=='Polygon':
        yield [[point(c) for c in ring.coords] for ring in [item.exterior,*item.interiors]]
    elif item.geom_type=='LineString':
        yield [point(c) for c in item.coords]

def mapdata(folder):
    for name,source in read(HERE/'geography.json').items():
        if hashlib.sha256((folder/name).read_bytes()).hexdigest()!=source['sha256']:
            raise ValueError('Geography release changed: '+name)
    result={'water':[],'rivers':[],'frontiers':[],'bounds':[WEST,merc(SOUTH),EAST,merc(NORTH)]}
    for layer in ['ocean','lakes','rivers']:
        for f in read(folder/layer)['features']:
            geom=shape(f['geometry'])
            if not clip.intersects(geom):continue
            coords=geom.intersection(clip).simplify(.008,preserve_topology=True)
            result['rivers' if layer=='rivers' else 'water'].extend(pieces(coords))
    context=read(WEB/'satellite-labels/context.json')
    for feat in context['lines']:
        if feat['kind']=='province' or len(feat['points'])<2:continue
        geom=LineString(feat['points'])
        if not clip.intersects(geom):continue
        for segment in pieces(geom.intersection(clip).simplify(.007)):
            result['frontiers'].append([feat['kind'],segment])
    # Only label countries at their existing map anchors.
    result['names']=[[r['name'],*point([r['x'],r['y']])] for r in context['labels'] if r['kind']!='admin'
                     and WEST<=r['x']<=EAST and SOUTH<=r['y']<=NORTH]
    result['waters']=[[name,*point([x,y])] for name,x,y in [('里海',50.5,42),('咸海',59.1,45.6),('巴尔喀什湖',74.45,46.25),('伊塞克湖',77.25,42.46),('拉多加湖',31.51,60.86),('黑海',34.7,43)]]
    with zipfile.ZipFile(folder/'relief.zip') as z:
        im=Image.open(io.BytesIO(z.read('SR_50M.tif')))
        if im.size!=(10800,5400) or im.mode!='L':raise ValueError('unexpected terrain asset')
        # Preproject the physical relief to Web Mercator for a single image draw.
        im=im.crop(((WEST+180)*30,(90-NORTH)*30,(EAST+180)*30,(90-SOUTH)*30))
        h=int((merc(NORTH)-merc(SOUTH))*30)
        ys=np.linspace(merc(NORTH),merc(SOUTH),h)
        rows=(NORTH-np.degrees(np.arctan(np.sinh(np.radians(ys)))))*30-.5
        origin=np.clip(np.floor(rows).astype(int),0,im.height-1)
        raw=np.asarray(im,dtype=float)
        frac=np.clip(rows-origin,0,1)[:,None]
        tex=raw[origin]*(1-frac)+raw[np.minimum(origin+1,im.height-1)]*frac
        background=np.clip(np.array([242,242,230])+(tex[:,:,None]-206)*np.array([.65,.55,.58]),0,255)
        buf=io.BytesIO();Image.fromarray(background.astype('uint8')).save(buf,format='JPEG',quality=88,optimize=True)
        result['image']='data:image/jpeg;base64,'+base64.b64encode(buf.getvalue()).decode('ascii')
    return result

def build(folder,page):
    code="""require('./engine.js');require('./dates.js');
    const data=CorridorDates.bundled(require('./catalog.json'));delete data.supplement;
    process.stdout.write(JSON.stringify(data));"""
    catalog=json.loads(subprocess.check_output(['node','-e',code],cwd=SOURCE))
    trackbytes=(HERE.parent/'tracks.json').read_bytes()
    if hashlib.sha256(trackbytes).hexdigest()!=catalog['trackSHA256']:raise ValueError('tracks changed')
    geo=mapdata(folder)
    data={'APP_CSS':(HERE/'preview.css').read_text(),'TERRAIN':dump(geo),'SCHEDULE':dump(catalog),
          'TRACKS':dump(json.loads(trackbytes)), 'ENGINE':(SOURCE/'engine.js').read_text(),'APP_JS':(HERE/'preview.js').read_text()}
    text=(HERE/'index.html').read_text()
    for name,body in data.items():
        token='@@'+name+'@@'
        if text.count(token)!=1:raise ValueError(name)
        text=text.replace(token,body)
    if '@@' in text:raise ValueError('unresolved placeholder')
    page.parent.mkdir(exist_ok=True,parents=True)
    page.write_text(text)
    print('Offline snapshot',page.name,page.stat().st_size,'bytes',len(geo['frontiers']),'boundary paths')
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('folder',type=Path)
    ap.add_argument('output',type=Path)
    args=ap.parse_args()
    build(args.folder,args.output)
