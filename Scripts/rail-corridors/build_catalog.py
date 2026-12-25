"""Compile dated KTZ examples. This is a fixed timetable, never a service calendar."""
from datetime import date,timedelta
from pathlib import Path
from urllib.parse import urlparse,parse_qs
from zoneinfo import ZoneInfo
from datetime import datetime
import argparse,hashlib,json,math,re
from build_tracks import CHAINS,HERE,WEB,distance

HERE_WEB=WEB/'corridors'
ZONES={'kz':'Asia/Almaty','uz':'Asia/Tashkent','kg':'Asia/Bishkek','tj':'Asia/Dushanbe',
       'by':'Europe/Minsk','ru':'Europe/Moscow'}
COUNTRIES={'kz':'哈萨克斯坦','uz':'乌兹别克斯坦','kg':'吉尔吉斯斯坦','tj':'塔吉克斯坦','by':'白俄罗斯','ru':'俄罗斯'}
END={'329Щ':'伏尔加斯基'}
def require(ok,reason):
    if not ok:raise ValueError(reason)
def read(p):return json.loads(p.read_bytes())
def minutes(t):
    if not t:return None
    h,m=map(int,t.split(':'))
    require(0<=h<24 and 0<=m<60,'bad time')
    return h*60+m
def day_at(origin,minute):return (origin+timedelta(days=minute//1440)).isoformat()

def compile_catalog(check_only=True):
    source=read(HERE/'schedule.json')
    stops=read(HERE/'stations.json')
    trackfile=HERE/'tracks.json'
    shapes=read(trackfile)
    ways=read(HERE/'ways.json')
    require(set(shapes)==set(CHAINS)==set(ways),'missing geometry')
    alias={}
    for code,s in stops.items():
        require(s['source'] not in alias and re.fullmatch('[A-Z]{3}',code),'ambiguous station')
        alias[s['source']]=code
        # The KTZ board at Merke uses the Kyrgyz railway clock. Its remaining
        # duration and the neighbouring board at Turksib agree in absolute time.
        zone=ZONES['kg' if code=='MER' else 'kz' if code=='ILE' else s['country']]
        # Iletsk-1 uses UTC+5, Orenburg and the rest of this timetable use Moscow rail time.
        s['zone']=zone
        s['offset']=int(datetime(2026,12,26,12,tzinfo=ZoneInfo(zone)).utcoffset().total_seconds()//60)
    shape_sums={}
    for line,shape in shapes.items():
        pts=[];x=y=0
        for dy,dx in zip(shape['deltas'][::2],shape['deltas'][1::2]):
            x+=dx;y+=dy;pts.append([x/1e7,y/1e7])
        require(len(shape['deltas'])==len(pts)*2 and len(pts)>1,'incomplete coordinate pair')
        require(list(shape['stops'])==CHAINS[line][1].split(),'control point sequence')
        for k,pos in shape['stops'].items():
            require(distance(pts[pos],stops[k]['xy'])<=250,'bad station offset '+k)
        cumulative=[0]
        for a,b in zip(pts,pts[1:]):
            d=distance(a,b)
            require(0<d<1500,'missing track '+line)
            cumulative.append(cumulative[-1]+d)
        require(len(ways[line])==len(shape['stops'])-1,'link count')
        for proof in ways[line]:
            a,b=(shape['stops'][proof[k]] for k in ('start','end'))
            require(a<b and proof['ways'] and abs(cumulative[b]-cumulative[a]-proof['metres'])<1.0,'segment mismatch')
        shape_sums[line]={k:cumulative[v] for k,v in shape['stops'].items()}
    output=[]
    for rec in source['journeys']:
        train=rec['train'];origin=date.fromisoformat(rec['day']);line=rec['line']
        board=source['boards'][rec['evidence'][0]]
        query=parse_qs(urlparse(board['url']).query)
        require(query['station_schedule_form[date]']==[origin.strftime('%d-%m-%Y')] and
                query['station_schedule_form[station]']==[rec['sourceCode']], 'wrong station or departure date')
        clock=stops[alias[rec['sourceStops'][0][0]]]['offset']
        visits=[];last=-1;observed={}
        for name,arrival,departure in rec['sourceStops']:
            k=alias[name]
            require(k in shape_sums[line] and k not in observed,'wrong corridor or repeated station')
            here=stops[k]['offset']
            for epoch in [datetime.combine(origin+timedelta(days=i),datetime.min.time(),tzinfo=ZoneInfo(stops[k]['zone'])) for i in [0,1,2,3,4]]:
                require(epoch.utcoffset().total_seconds()==here*60,'DST boundary requires an explicit source time')
            row=[k]
            for t in (arrival,departure):
                local=minutes(t)
                if local is None:row.append(None);continue
                when=local+clock-here
                while when<last:when+=1440
                require(last<0 or when-last<850,'clock or day mismatch '+train)
                last=when;row.append(when)
            if visits:
                prev=visits[-1]
                interval=row[1]-prev[2]
                length=abs(shape_sums[line][prev[0]]-shape_sums[line][k])
                require(interval>0 and length>0 and .06*length/interval<275,'impossible interval '+train+' '+k)
            observed[k]=row
            visits.append(row)
        first=visits[0][2];last=visits[-1][1]
        require(0<=first<1440 and last>first and visits[0][1] is None,'unusable departure')
        if rec['section']:
            require(train in END and rec['checks'][-1][0]==visits[-1][0] and last-first<rec['originDuration'],'invalid truncated itinerary')
            visits[-1][2]=None
        else:
            require(rec['finalBoard'][1]==day_at(origin,last+stops[visits[-1][0]]['offset']-clock) and last-first==rec['originDuration'] and visits[-1][2] is None,'arrival mismatch')
        # All intermediate times use the same timeline before converting for display.
        for k,d,scode,t,remaining in rec['checks']:
            dep=observed[k][2]
            if dep is None and rec['section']:dep=first+rec['originDuration']-remaining
            local=dep+stops[k]['offset']-clock
            require(day_at(origin,local)==d and local%1440==minutes(t) and
                    first+rec['originDuration']-dep==remaining,'date, local clock or duration mismatch '+train)
        positions=[shapes[line]['stops'][r[0]] for r in visits]
        require(positions in [sorted(positions),sorted(positions,reverse=True)],'wrong direction')
        record=dict(id=train+'-'+rec['day'],train=train,line=line,day=rec['day'],calls=visits,source=rec['sourceCode'])
        if rec['section']:record['beyond']=END[train]
        if rec.get('carrier'):
            require(rec['carrier']['train']==train,'operator code mismatch')
            record['operator']=rec['carrier']['company']
        if rec['omitted']:record['untimed']=rec['omitted']
        output.append(record)
    require(len({x['id'] for x in output})==len(output),'ambiguous departure')
    require(set(stops)=={v[0] for x in output for v in x['calls']},'unexpected station')
    parts={}
    for line,path in shapes.items():
        payload=(json.dumps({line:path},ensure_ascii=False,separators=(',',':'))+'\n').encode()
        parts[line]=dict(sha256=hashlib.sha256(payload).hexdigest(),bytes=len(payload))
        split=HERE_WEB/'tracks'/f"{line}-{parts[line]['sha256'][:16]}.json"
        if check_only:
            require(split.read_bytes()==payload,'broken track '+line)
        else:
            split.parent.mkdir(exist_ok=True)
            split.write_bytes(payload)
    ends={r['train']:[r['finalBoard'][0] if r['finalBoard'] else r['checks'][-1][2],r['fullDestination']] for r in source['journeys']}
    # Inline only the verified date differences, never a recurrence rule.
    # A newly posted date file is fetched explicitly, not on the first map load.
    extra=[]
    for t in read(HERE_WEB/'plans.json'):
        base=next(r for r in output if r['train']==t['train'])
        require(t['track']==parts[base['line']]['sha256'] and t['terminal']==ends[t['train']][0],
                'supplement does not match the current route')
        require(t['schema']==1,'unknown dated train format')
        item={k:v for k,v in t.items() if k not in ('schema','track','terminal')}
        if item['calls']==base['calls']:del item['calls']
        extra.append(item)
    return dict(schema=2,supplement=extra,asOf=source['retrieved'],countries=COUNTRIES,trackFiles=parts,ends=ends,
                trackSHA256=hashlib.sha256(trackfile.read_bytes()).hexdigest(),stations=stops,trips=output)

if __name__=='__main__':
    args=argparse.ArgumentParser(description=__doc__)
    args.add_argument('--check',action='store_true')
    args=args.parse_args()
    data=compile_catalog(args.check)
    dest=HERE_WEB/'catalog.json'
    content=json.dumps(data,ensure_ascii=False,separators=(',',':'))+'\n'
    if args.check:require(dest.read_text()==content,'catalog differs')
    else:dest.write_text(content)
    trips=data['trips']
    print('OK',len(data['countries']),'countries',len(CHAINS),'reference paths',len(trips),'dated trips',
          len({x['train']for x in trips}),'numbers',len(data['stations']),'stops',sum(len(r['calls'])-1 for r in trips),'departures')
