"""Audit one OSM route/way snapshot and compare its relation IDs to a published feed."""
import json,hashlib,re,sys
from pathlib import Path
from collections import Counter

def load(p):
    return json.loads(Path(p).read_bytes())

def lifecycle(t,date):
    inactive={'construction','proposed','disused','abandoned','razed','removed','demolished','planned','inactive','suspended'}
    for k in ('railway','state','status'):
        if t.get(k) in inactive:return k+'='+t[k]
    for k in sorted(inactive):
        for field in (k,k+':railway',k+':route'):
            if t.get(field,'').strip().lower() not in ('','no','false','0'):return field
    for k in ('opening_date','start_date'):
        if re.fullmatch(r'\d{4}(-\d\d){0,2}',t.get(k,'')) and t[k]>date:return k
    return None

def audit(raw,feed,dest):
    s=load(raw);stamp=s['osm3s']['timestamp_osm_base']
    assert not s.get('remark') and stamp[:10]>=load(feed)['sourceDate']
    ways={e['id']:e.get('tags',{})for e in s['elements'] if e['type']=='way'}
    assert ways
    old={}
    for c in load(feed)['chunks']:
        path=Path(feed).parent/(c['hash']+'.json')
        assert hashlib.sha256(path.read_bytes()).hexdigest()==c['hash']
        for row in load(path):old[int(row['route']['id'].split('/')[-1])]=row['city']
    skips=[];kept=set();total=set();geo=set()
    for r in s['elements']:
        t=r.get('tags',{})
        if r['type']!='relation' or t.get('type')!='route' or t.get('route') not in ('subway','tram','light_rail','monorail'):continue
        rid=r['id'];total.add(rid);rc=lifecycle(t,stamp[:10])
        for i,m in enumerate(r['members']):
            if m['type']!='way' or m.get('role','') not in ('','route','forward','backward','inactive'):continue
            assert m['ref'] in ways and 'geometry' in m
            if len(m['geometry'])<2:continue
            geo.add(rid)
            why=rc or ('inactive role' if m.get('role')=='inactive' else lifecycle(ways[m['ref']],stamp[:10]))
            if why:
                skips.append(dict(relation=rid,memberIndex=i,way=m['ref'],reason=why))
                m['role']='excluded:'+why
            else:kept.add(rid)
    result=dict(stamp=stamp,old=len(old),drawable=len(geo),added=sorted(geo-old.keys()),missing=sorted(old.keys()-geo),
                excludedOnly=sorted(geo-kept),reviewOnly=len(kept),segments=skips)
    Path(dest).mkdir(exist_ok=True)
    Path(dest,'audit.json').write_text(json.dumps(result,ensure_ascii=False,indent=2))
    Path(dest,'filtered.json').write_text(json.dumps(s,ensure_ascii=False))
    print({k:v for k,v in result.items() if k!='segments'})
    print('affected',len({i['relation'] for i in skips}),len(skips),Counter(i['reason'] for i in skips))
    print('for review',Counter(old.get(i) for i in geo-kept))
if __name__=='__main__':audit(*sys.argv[1:])
