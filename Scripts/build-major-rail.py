"""Compile checked source snapshots to the six-system station board. No network writes.
Usage: python3 Scripts/build-major-rail.py INPUT OUTPUT YYYY-MM-DD [DAYS]
File names, providers and terms are in Web/station-directory/major/NOTICE.md.
"""
import csv,io,sys,zipfile,datetime as dt,json,re,collections,unicodedata,hashlib,gzip
from pathlib import Path
T,O=map(Path,sys.argv[1:3]);O.mkdir(exist_ok=True,parents=True)
day=dt.date.fromisoformat(sys.argv[3]);duration=int(sys.argv[4]) if len(sys.argv)>4 else 363
dates=[(day+dt.timedelta(days=i)).strftime('%Y%m%d') for i in range(-3,duration+2)]
def save(name,data):
 s=json.dumps(data,ensure_ascii=False,separators=(',',':'))
 (O/(name+'.json')).write_text(s);print(name,len(s),flush=True)
def digest(b):return hashlib.sha256(b).hexdigest()
def seconds(t):
 if not t:return -1
 h,m,s=map(int,t.split(':'));assert 0<=h<120 and 0<=m<60 and 0<=s<60
 return h*3600+m*60+s
def shape_points(points):
 # Display generalization only. Endpoints remain exact to 1e-5 degrees.
 import math
 keep={0,len(points)-1};stack=[(0,len(points)-1)]
 while stack:
  s,e=stack.pop()
  if e-s<2:continue
  a,b=points[s];c,d=points[e];cs=math.cos(math.radians(a))
  x,y=c-a,(d-b)*cs;ll=max(1e-14,x*x+y*y)
  worst,index=(0.00013**2,-1)
  for i in range(s+1,e):
   m,n=points[i];u,v=m-a,(n-b)*cs;w=max(0,min(1,(u*x+v*y)/ll))
   dist=(u-w*x)**2+(v-w*y)**2
   if dist>worst:worst,index=dist,i
  if index>=0:keep.add(index);stack.extend([(s,index),(index,e)])
 return [[round(a,5),round(b,5)]for a,b in (points[i]for i in sorted(keep))]
def make(kind):
 isNL=kind=='nl';isUS=kind=='us'
 z=zipfile.ZipFile(T/('us3' if isUS else 'sncf')) if not isNL else None
 def read(k):
  if isNL:
   stream=gzip.open(T/'nl-stop_times.gz','rt',encoding='utf-8-sig') if k=='stop_times' else open(T/('nl-'+k),encoding='utf-8-sig')
  else:stream=io.TextIOWrapper(z.open(k+'.txt'),encoding='utf-8-sig')
  with stream:yield from csv.DictReader(stream)
 agency={r['agency_id']:r for r in read('agency')}
 routes={r['route_id']:r for r in read('routes') if r['route_type']=='2' and (not isUS or r['agency_id']=='51')}
 stops={r['stop_id']:r for r in read('stops')}
 cal=collections.defaultdict(set)
 if ((T/'nl-calendar').exists() if isNL else 'calendar.txt' in z.namelist()):
  for r in read('calendar'):
   for d in dates:
    if r['start_date']<=d<=r['end_date'] and r['monday tuesday wednesday thursday friday saturday sunday'.split()[dt.datetime.strptime(d,'%Y%m%d').weekday()]]=='1':cal[r['service_id']].add(d)
 if ((T/'nl-calendar_dates').exists() if isNL else 'calendar_dates.txt' in z.namelist()):
  for r in read('calendar_dates'):
   if dates[0]<=r['date']<=dates[-1]:
    if r['exception_type']=='1':cal[r['service_id']].add(r['date'])
    elif r['exception_type']=='2':cal[r['service_id']].discard(r['date'])
    else:raise ValueError('Invalid calendar_dates exception')
 trips={r['trip_id']:r for r in read('trips') if r['route_id'] in routes and cal.get(r['service_id'])}
 calls=collections.defaultdict(list)
 for r in read('stop_times'):
  tid=r['trip_id']
  if tid not in trips:continue
  calls[tid].append((int(r['stop_sequence']),r['stop_id'],seconds(r['arrival_time']),seconds(r['departure_time']),
                     r.get('pickup_type','0'),r.get('drop_off_type','0')))
 shapes={}
 if isUS:
  wanted={r['shape_id'] for r in trips.values() if r.get('shape_id')}
  pending=collections.defaultdict(list)
  for r in read('shapes'):
   if r['shape_id'] in wanted:pending[r['shape_id']].append((int(r['shape_pt_sequence']),float(r['shape_pt_lat']),float(r['shape_pt_lon'])))
  shapes={k:shape_points([(lat,lon)for _,lat,lon in sorted(v)])for k,v in pending.items() if len(v)>1}
  assert set(shapes)==wanted
 days={};runs=[];used={};patterns={};platforms={};stationIndex=collections.defaultdict(list)
 for tid,t in trips.items():
  path=sorted(calls[tid]);assert len(path)>1 and len(set(x[0] for x in path))==len(path)
  rt=routes[t['route_id']];ag=agency[rt['agency_id']];assert ag['agency_timezone']=={'nl':'Europe/Amsterdam','fr':'Europe/Paris','us':'America/New_York'}[kind]
  dmask=''.join('1' if d in cal[t['service_id']] else '0' for d in dates)
  ds=days.setdefault(dmask,len(days))
  ids=[];tm=[];arrivals=[]
  for i,(seq,s,arrival,departure,pickup,dropoff) in enumerate(path):
   row=stops[s];g=row.get('parent_station') or s;base=stops.get(g,row)
   if g not in used:
    used[g]=[base['stop_name'],float(base['stop_lat']),float(base['stop_lon']),base.get('stop_timezone') or ag['agency_timezone'],g]
   ids.append(platforms.setdefault((s,g,row.get('platform_code','')),len(platforms)))
   tm.append(departure if pickup not in ('1','2','3') and departure>=0 and i<len(path)-1 else -1)
   arrivals.append(arrival if dropoff not in ('1','2','3') and arrival>=0 and i>0 else -1)
  if max(tm)<0:continue
  route=rt['route_short_name'] or rt['route_long_name']
  label=t.get('trip_short_name') or ''
  if kind=='fr':
   cat=tid.split(':')[1]
   label=t['trip_headsign']
   route={'OUI':'TGV INOUI','OGO':'OUIGO','LYR':'TGV Lyria','IC':'Intercités','ICN':'Intercités de nuit'}.get(cat,cat)+(' '+rt['route_short_name'] if rt['route_short_name'] else '')
  if isNL:route=t.get('trip_long_name') or route
  to=stops[path[-1][1]]['stop_name'] if kind=='fr' else t['trip_headsign'] or stops[path[-1][1]]['stop_name']
  i=len(runs)
  runs.append([tid,ds,patterns.setdefault(tuple(ids),len(patterns)),tm,route,label,to,ag['agency_name'],
               rt['route_long_name'],t['route_id'],t.get('shape_id') if isUS else None,arrivals,ag['agency_timezone']])
  for s in dict.fromkeys(x[1] for x in path):stationIndex[stops[s].get('parent_station') or s].append(i)
 for k in stationIndex:stationIndex[k]=sorted(set(stationIndex[k]))
 assert runs and used and any(day.strftime("%Y%m%d") in days for days in cal.values())
 info=next(read('feed_info')) if not isNL else {}
 if isNL:
  assert (T/'nl-licenses').read_text().splitlines()[1].strip()==',CC0-1.0,'
  info=dict(feed_start_date=min(min(c) for c in cal.values() if c),feed_end_date=max(max(c) for c in cal.values() if c),feed_version=day.isoformat())
 if info:assert info['feed_start_date']<=day.strftime('%Y%m%d')<=info['feed_end_date']
 base=dict(shapes=shapes,dates=dates,days=list(days),patterns=list(patterns),platforms=list(platforms),stations=used,runs=runs,index=stationIndex,
   valid=[max(dates[0],info['feed_start_date']),min(dates[-1],info['feed_end_date'])],version=info.get('feed_version',day.isoformat()),provider=kind,
   sha256=digest(Path(z.filename).read_bytes()) if z else digest((T/'nl-trips').read_bytes()))
 save(kind,base)
 print('summary',kind,len(used),len(runs),len(patterns),len(days),sum(list(days)[x[1]][3]=='1' for x in runs),flush=True)
def norm(s):
 return ''.join(c for c in unicodedata.normalize('NFKD',s.lower()) if c.isalnum())
def boards():
 de=[]
 for s in (T/'dbdata').read_text().splitlines():
  row=json.loads(s);loc=row.get('location') or {}
  if re.fullmatch('80[0-9]{5}',row['id']) and loc.get('latitude'):
   de.append([row['name'],loc['latitude'],loc['longitude'],row['id']])
 gb=[]
 for r in json.loads((T/'gb').read_text()):
  slug=re.sub('[^a-z0-9]+','-',r['stationName'].lower().replace("'","").replace('’','').replace('&','and')).strip('-')
  slug={'KGX':'london-kings-cross','EDB':'edinburgh','PAD':'london-paddington','BHM':'birmingham-new-street'}.get(r['crsCode'],slug)
  gb.append([r['stationName'],r['lat'],r['long'],r['crsCode'],slug])
 jr=dict(re.findall(r'list([0-9]+).html">([^<（]+)',(T/'jp2').read_text()))
 pins=json.loads(Path('Web/station-directory/world-stations.json').read_text())
 boxes={'仙台':38.26,'福島':37.75,'大宮':35.91,'郡山':37.4,'横浜':35.466,'上野':35.71,'新宿':35.69,'大曲':39.46,'長野':36.64,'小山':36.31,'高崎':36.32,'東京':35.681,'水戸':36.37,'品川':35.63,'秋田':39.72,'村山':38.48,'熊谷':36.14,'新庄':38.76,'千葉':35.61,'古川':38.57,'天童':38.36}
 jp=[]
 for code,name in jr.items():
  matches=[r for r in pins if r[0]==name and 35.2<=r[2]/1e7<=41 and 137.8<=r[3]/1e7<=142.3 and abs(r[2]/1e7-boxes.get(name,r[2]/1e7))<0.04]
  if not matches:continue
  if max(r[2] for r in matches)-min(r[2] for r in matches)>120000 or max(r[3] for r in matches)-min(r[3] for r in matches)>120000:continue
  jp.append([name,matches[0][2]/1e7,matches[0][3]/1e7,code])
 info=json.loads((T/'jrcja').read_text(encoding='utf-8-sig'))['constant']
 central=[]
 for ident in info['stationTokaido']:
  n=info['station'][ident]
  hits=[r for r in pins if r[0]==n and 34.4<=r[2]/1e7<=35.8 and 135.4<=r[3]/1e7<=139.9]
  assert hits and max(r[2]for r in hits)-min(r[2]for r in hits)<150000 and max(r[3] for r in hits)-min(r[3] for r in hits)<150000,n
  central.append([n,hits[0][2]/1e7,hits[0][3]/1e7,ident])
 print('index',len(de),len(gb),len(jp),len(central));save('stations',dict(de=de,gb=gb,jr=jp,tokaido=central,train=info['train'],stationsJP=info['station']))
if __name__=='__main__':
 for key in sys.argv[5:] or ['stations','us','fr','nl']:
  if key=='stations':boards()
  else:make(key)
