"""Audit the curated KTZ timetable rows against the indicated local snapshots.

Only extract timetable facts. Do not retain raw HTML, form metadata or request
state. Use the original local archival files during ingestion, not a live site.
"""
from datetime import datetime
import argparse, hashlib, json
from pathlib import Path
from urllib.parse import parse_qs,urlsplit
from bs4 import BeautifulSoup
from build_catalog import HERE, WEB, minutes, read, require

def table(raw):
    soup=BeautifulSoup(raw,'html.parser')
    fields={x.get('name'):x.get('value') for x in soup.select('input[name*="station_schedule_form"]')}
    code=fields['station_schedule_form[station]']
    day=fields['station_schedule_form[date]']
    require(" - "+day in ' '.join(' '.join(soup.stripped_strings).split()),'missing board date')
    group=None;out=[]
    for row in soup.select('table tr'):
        cells=row.select('td')
        if len(cells)!=7:
            group=row.get_text(' ',strip=True)
            continue
        for e in row.select('span.mobile.only'):e.decompose()
        items=[' '.join(c.stripped_strings).strip()for c in cells][:6]
        out.append((group,*items))
    return code,day,out

def raw_duration(text):
    number,_,body=text.rpartition('.')
    require(body.endswith(':00'),'unexpected clock precision')
    return int(number or 0)*1440+minutes(body[:-3])

def validate(src):
    plan=read(HERE/'schedule.json')
    paths=read(WEB/'corridors/catalog.json')
    lookup={r['id']:r for r in paths['trips']}
    records={};raws={}
    for file in src.iterdir():
        if not file.is_file() or file.suffix or file.stat().st_size>1_500_000:continue
        digest=hashlib.sha256(file.read_bytes()).hexdigest()
        raws[digest]=file
    for name,board in plan['boards'].items():
        raw=raws[board['sha256']].read_bytes()
        code,day,content=table(raw)
        query=parse_qs(urlsplit(board['url']).query)
        require(query['station_schedule_form[station]']==[code] and query['station_schedule_form[date]']==[day],name)
        records[name]=(code,datetime.strptime(day,'%d-%m-%Y').date().isoformat(),content)
    counts={'boards':len(records),'departures':0,'terminations':0,'crosschecks':0,'timedCalls':0,'carriers':0}
    for v in plan['journeys']:
        num=v['train'];key=num+'-'+v['day'];trip=lookup[key]
        def find(role,code,day,departure):
            hits=[]
            for name in v['evidence']:
                c,d,rows=records[name]
                if (code,day)!=(c,d):continue
                hits.extend(r for r in rows if r[0].startswith(role) and r[4]==num and r[1][:5]==departure)
            require(len(hits)==1,'ambiguous or missing board for '+key+' '+code+' '+day)
            return hits[0]
        dep=v['sourceStops'][0][2]
        first=find('Өтеу',v['sourceCode'],v['day'],dep)
        require(raw_duration(first[2])==v['originDuration'] and
                v['sourceStops'][0][0].startswith(first[5]) and v['fullDestination'].startswith(first[6]),
                'origin mismatch '+key)
        counts['departures']+=1
        if not v['section']:
            final=find('Келе',*v['finalBoard'],dep)
            require(final[1:7]==first[1:7] and final[3][:5]==v['sourceStops'][-1][1],'terminus mismatch '+key)
            counts['terminations']+=1
        for sta,day,code,leave,remaining in v['checks']:
            mid=find('Транз',code,day,leave)
            require(raw_duration(mid[2])==remaining and mid[3:7]==first[3:7],'intermediate mismatch '+key+' '+sta)
            counts['crosschecks']+=1
        raw=raws[v['detailSHA256']].read_bytes()
        h=BeautifulSoup(raw,'html.parser').select_one('table')
        head=' '.join(' '.join(h.select_one('tr').stripped_strings).split())
        require(head=='№ поезда: '+num+' '+v['sourceStops'][0][0]+' '+v['fullDestination'],'route heading '+key)
        timed=[];omitted=[]
        for r in h.select('tr'):
            fields=[' '.join(c.stripped_strings).strip() for c in r.select('td')]
            if len(fields)!=4 or fields[0]=='Станция':continue
            label,arr,dwell,leave=fields
            label=label.removeprefix('Станция ').strip()
            if not (arr or leave):
                omitted.append(label)
                continue
            if dwell:
                require((minutes(leave[:5])-minutes(arr[:5]))%1440==raw_duration(dwell),'dwell '+key+' '+label)
            timed.append([label,arr[:5],leave[:5]])
            if v['section'] and label==v['sourceStops'][-1][0]:break
        require(timed==v['sourceStops'] and omitted==v['omitted'] and len(timed)==len(trip['calls']),'stops '+key)
        counts['timedCalls']+=len(timed)
        if 'carrier' in v:
            c=v['carrier'];h=BeautifulSoup(raws[c['sha256']].read_bytes(),'html.parser')
            hits=[]
            for item in h.select('.train'):
                r=item.select_one('.train-route')
                if r and r.get('data-train_number')==num and r.get('data-station')==c['station'] and r.get('data-date','')[:10]==c['localDate']:
                    hits.append(' '.join(item.stripped_strings).split('→')[0])
            require(hits and all(c['company'] in h for h in hits),'carrier '+key)
            counts['carriers']+=1
    print('PASS',counts)
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('folder',type=Path)
    validate(p.parse_args().folder)
