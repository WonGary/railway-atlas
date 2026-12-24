"""Build a dated timetable snapshot from reviewed GTFS archives and feeds.csv.
Usage: python3 Scripts/build-station-operations.py INPUT_DIR Web/station-directory/operations.json
Archive names use the feed ID and .zip. Review agency_timezone, licence and calendar
on each new feed before adding it. Only the listed railway feeds are bundled.
"""
import csv,zipfile,io,json,sys,hashlib,re,collections
from pathlib import Path
T=Path(sys.argv[1])
def compact(v):return json.dumps(v,ensure_ascii=False,separators=(',',':'))
allrows=list(csv.DictReader(open(T/'feeds.csv',encoding='utf-8-sig')))
gtfs=[r for r in allrows if r['status']=='active' and r['data_type']=='gtfs']
live=collections.defaultdict(set)
for i in allrows:
 if i['data_type']=='gtfs_rt' and i['status']=='active':
  for x in re.findall(r'[a-z]+-[\w-]+',i['static_reference']):
   live[x].update(k for k in i['entity_type'].split('|') if k in ('tu','vp','sa'))
sources=[]
for i in gtfs:
 try:b=[round(float(i['location.bounding_box.'+k]),5) for k in ('minimum_latitude','minimum_longitude','maximum_latitude','maximum_longitude')]
 except ValueError:continue
 name=i['provider'].strip()
 if len(name)>160:name=name[:157]+'…'
 sources.append([i['id'],i['location.country_code'],name,b,sorted(live[i['id']]),i['is_official']=='True'])
data={'catalog':sources,'jp':[],'date':'2026-12-24'}
for row in gtfs:
 if row['id'] not in ['jbda-aketetsu-akechirailway','jbda-yamagatatetsudo-flowerliner','jbda-isetetu-iserailway','mdb-3176']:continue
 f=T/(row['id']+'.zip')
 z=zipfile.ZipFile(f)
 def read(k):return list(csv.DictReader(io.StringIO(z.read(k+'.txt').decode('utf-8-sig')))) if k+'.txt' in z.namelist() else []
 a=read('agency')[0];assert a['agency_timezone']=='Asia/Tokyo' and 'creativecommons.org/licenses/by/4.0' in row['urls.license']
 routes={r['route_id']:r for r in read('routes') if r['route_type'] in ('0','1','2')}
 stops={s['stop_id']:[s['stop_name'],float(s['stop_lat']),float(s['stop_lon'])] for s in read('stops')}
 translations=collections.defaultdict(list)
 for tr in read('translations'):
  if tr.get('table_name')=='stops' and tr.get('field_name')=='stop_name' and tr.get('language') in ('en','zh','zh-Hans'):
   translations[tr.get('field_value','')].append(tr['translation'])
 for item in stops.values():item.append(translations[item[0]])
 calendar={s['service_id']:[s['start_date'],s['end_date'],''.join(s[k]for k in 'sunday monday tuesday wednesday thursday friday saturday'.split()),{}] for s in read('calendar')}
 for s in read('calendar_dates'):calendar.setdefault(s['service_id'],['99999999','00000000','0000000',{}])[3][s['date']]=s['exception_type']
 times=collections.defaultdict(list)
 for r in read('stop_times'):
  sid=r['stop_id'];assert sid in stops
  times[r['trip_id']].append([int(r['stop_sequence']),sid,'',r['departure_time'],r.get('pickup_type','')])
 trips=[]
 shapes={};patterns=[]
 for r in read('trips'):
  if r['route_id'] not in routes:continue
  rt=routes[r['route_id']];calls=sorted(times[r['trip_id']])
  assert r['service_id'] in calendar and len(calls)>=2
  sig=tuple(c[1] for c in calls)
  if sig not in shapes:shapes[sig]=len(patterns);patterns.append(list(sig))
  offsets=[-1 if c[4]=="1" or not c[3] else sum(int(n)*fact for n,fact in zip(c[3].split(":"),(3600,60,1))) for c in calls]
  trips.append([r['service_id'],rt['route_long_name'] or rt['route_short_name'],r.get('trip_short_name',''),r['trip_headsign'] or stops[calls[-1][1]][0],shapes[sig],offsets])
 data['jp'].append(dict(patterns=patterns,company=a['agency_name'],site=a['agency_url'],source=row['urls.direct_download'],license=row['urls.license'],sha256=hashlib.sha256(f.read_bytes()).hexdigest(),stops=stops,calendar=calendar,trips=trips))
print(len(sources),len(set(i[1] for i in sources)),[(j['company'],len(j['trips'])) for j in data['jp']])
Path(sys.argv[2]).write_text(compact(data))
