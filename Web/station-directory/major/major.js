// Station operations, shared by JavaScriptCore and the browser.
// Only bundled code is evaluated. Remote HTML is treated as untrusted text.
globalThis.MajorRail=(()=>{
 const minute=60000, day=86400000, fmt=new Map();
 function stamp(ms,zone){
   if(!Number.isFinite(ms))throw Error("时刻无效");
   if(!fmt.has(zone))fmt.set(zone,new Intl.DateTimeFormat("sv-SE",{timeZone:zone,year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",hourCycle:"h23"}));
   return fmt.get(zone).format(new Date(ms)).replace(",","");
 }
 function date(day0,offset){return new Date(Date.parse(day0+"T00:00Z")+day*offset).toISOString().slice(0,10)}
 // GTFS measures from local noon minus 12 h, even on clock-change days.
 function start(d,z){
   const noon=Date.parse(d+"T12:00Z");
   let n=noon;
   for(let i=0;i<2;i++)n+=noon-Date.parse(stamp(n,z).replace(" ","T")+"Z");
   return n-12*3600000;
 }
 const norm=s=>String(s||"").toLowerCase().normalize("NFKD").replace(/\p{M}/gu,"").replace(/\bhbf\b/g,"hauptbahnhof").replace(/(?: station|bahnhof$|駅$|站$)/g,m=>m==="bahnhof"?"bahnhof":"").replace(/[^\p{L}\p{N}]/gu,"");
 const names={NYP:["New York Penn Station","Pennsylvania Station","Moynihan Train Hall"],BOS:["South Station"],WAS:["Washington Union Station"],LAX:["Los Angeles Union Station","Union Station"],CHI:["Chicago Union Station","Union Station"],PHL:["30th Street Station","William H. Gray III 30th Street Station"],SEA:["King Street Station"],PDX:["Portland Union Station","Union Station"],SAC:["Sacramento Valley Station"],SFC:["San Francisco"],EMY:["Emeryville"],"StopArea:OCE87686006":["Gare de Lyon","Paris Gare de Lyon"],"StopArea:OCE87391003":["Gare Montparnasse","Paris Montparnasse"],"StopArea:OCE87113001":["Paris Gare de l'Est","Gare de l'Est"],"StopArea:OCE87271007":["Gare du Nord","Paris Nord"],"StopArea:OCE87384008":["Gare Saint-Lazare"],"StopArea:OCE87547000":["Gare d'Austerlitz"],"8011160":["Berlin Hauptbahnhof (tief)","Berlin Central Station"],EDB:["Edinburgh"],KGX:["King's Cross"],"1039":["Tokyo"],"0866":["Shinjuku"],"0204":["Ueno"],"0788":["Shinagawa"]};
 function area(p){
   const provider=p.pid?.split(":")[0];
   if(["us","nl","fr","de","gb","jr","tokaido"].includes(provider))return provider==="tokaido"?"jr":provider;
   const within=(a,b,c,d)=>p.lat>=a&&p.lat<=c&&p.lon>=b&&p.lon<=d;
   if(within(18,-160,55,-63))return "us";
   if(within(30,128,46,146))return "jr";
   if(within(49.8,-8.7,59.4,1.9)&&!(p.lat<50.99&&p.lon>1.45))return "gb";
   if(within(50.72,3.3,53.6,7.22)&&p.lon<7.22)return "nl";
   if(within(41,-5.5,51.15,8.3)&&!(p.lat>49&&p.lon>6.5))return "fr";
   if(within(47,5.8,55.2,15.1))return "de";
   return "";
 }
 function match(p,pack,kind){
   if(!kind||!pack||["subway","tram","tram_stop","monorail"].includes(p.mode))return null;
   const input=new Set([p.name,...(p.alias||[])].map(norm).filter(Boolean));
   const picked=p.pid?.startsWith(kind+":")&&pack.stations?.[p.pid.slice(kind.length+1)];
   const rows=picked?[picked]:pack[kind]||Object.values(pack.stations||{}),found=[];
   for(const row of rows){
     const [name,y,x]=row,code=pack.stations?row[4]:row[3];
     if(Math.abs(y-p.lat)>.008)continue;
     const dist=111195*Math.hypot(y-p.lat,(x-p.lon)*Math.cos(y*Math.PI/180));
     if(dist>600)continue;
     if(p.pid && !p.pid.startsWith("tokaido:") && p.pid!==kind+":"+code)continue;
     const known=p.uic&&String(p.uic)===String(code).replace("StopArea:OCE","");
     const simple=kind==="us"?name.replace(/ Amtrak( Station)?$/i,""):name;
     if(!known&&![name,simple,...names[code]||[]].some(n=>input.has(norm(n))))continue;
     found.push({kind,name,code,dist,slug:kind==="gb"?row[4]:"",zone:pack.stations?row[3]:({de:"Europe/Berlin",gb:"Europe/London",jr:"Asia/Tokyo"})[kind]});
   }
   const choices=[...new Map(found.map(v=>[v.code,v])).values()];
   return choices.length===1?choices[0]:null;
 }
 const sources={fr:"SNCF Voyageurs",nl:"OVapi / OpenOV",us:"Amtrak · Amtraker",gb:"National Rail",de:"DBF · IRIS",jr:"JR 东日本时刻表"};
 function url(m){
   switch(m.kind){
    case "de":return /^80\d{5}$/.test(m.code)?"https://dbf.finalrewind.org/"+m.code+".json?version=raw&limit=40":"";
    case "gb":return /^[a-z0-9-]+$/.test(m.slug)?"https://www.nationalrail.co.uk/live-trains/departures/"+m.slug+"/":"";
    case "jr":return /^\d{4}$/.test(m.code)?"https://timetables.jreast.co.jp/timetable/list"+m.code+".html":"";
    case "fr":return "https://proxy.transport.data.gouv.fr/resource/sncf-gtfs-rt-trip-updates";
    case "nl":return "https://gtfs.ovapi.nl/nl/trainUpdates.pb";
    case "us":return "https://api-v3.amtraker.com/v3/trains";
   }
 }
 const fields=(when,service,to,operator,detail,extra={})=>({when,service:String(service||""),to:String(to||""),operator:operator||"",detail,...extra});
 // Schedule rows are immutable. Only the small per-query status overlay is mutable.
 const planCache=new WeakMap();
 function timetable(m,data,now,offset){
   const out=[],today=stamp(now,m.zone).slice(0,10),target=date(today,offset),starts=new Map(),dates=data.dates;
   let cache=planCache.get(data);
   if(!cache){cache=new Map();planCache.set(data,cache)}
   const cacheID=m.code+"|"+m.zone+"|"+target;
   if(cache.has(cacheID))return cache.get(cacheID).map(r=>({...r}));
   const days=[];
   for(let delta=m.kind==="us"?-4:-1;delta<=1;delta++){
     const d=date(target,delta),i=dates.indexOf(d.replaceAll("-",""));
     if(i>=0)days.push([i,d]);
   }
   const pathFacts=new Map();
   for(const ri of data.index[m.code]||[]){
     const [id,ci,pi,times,line,no,to,operator,long,routeID,shape]=data.runs[ri],path=data.patterns[pi];
     for(let i=0;i<path.length;i++){
       const [stop,station,platform]=data.platforms[path[i]];
       if(station!==m.code||times[i]<0)continue;
       for(const [j,d] of days){
         if(data.days[ci][j]!=="1")continue;
         if(!starts.has(d))starts.set(d,start(d,m.kind==="us"?"America/New_York":m.zone));
         const planned=starts.get(d)+times[i]*1000,when=stamp(planned,m.zone);
         if(when.slice(0,10)!==target)continue;
         let facts=pathFacts.get(pi);
         if(!facts){
           const stops=path.map(x=>data.stations[data.platforms[x][1]]);
           facts={points:stops.map(c=>[c[1],c[2]]),stops:stops.map(c=>c[0])};
           pathFacts.set(pi,facts);
         }
         const via=facts.stops.slice(i+1);
         const service=[line,no].filter(Boolean).join(" ");
         const r=fields(when,service,to,operator,"计划",{
            id,routeID,line,no,planned,stop,platform,via,day:d.replaceAll("-",""),origin:data.stations[data.platforms[path[0]][1]][0],
            shape,points:facts.points,stops:facts.stops,index:i,unique:path.filter(x=>data.platforms[x][0]===stop).length===1,description:long,base:startLabel(d,target)
         });
         out.push(r);
       }
     }
   }
   if(cache.size>=5)cache.delete(cache.keys().next().value);
   cache.set(cacheID,out.map(r=>({...r})));
   return out;
 }
 function journey(pack,trip,day,boardingStop,stopIndex){
   if(!pack?.stations||!Array.isArray(pack.dates)||!Array.isArray(pack.runs))throw Error("此运营方没有随包全日计划");
   const index=pack.dates.indexOf(String(day).replaceAll("-",""));
   if(index<0)throw Error("该计划表未覆盖此运营日");
   const found=pack.runs.filter(run=>run[0]===trip&&pack.days[run[1]]?.[index]==="1");
   if(found.length!==1)throw Error(found.length?"同一运营日有多个时刻版本，暂不能确定":"运营日快照未收录该车次");
   const run=found[0],path=pack.patterns[run[2]],arrivals=run[11],zone=run[12];
   if(!Array.isArray(arrivals)||arrivals.length!==path.length||typeof zone!=="string")
     throw Error("计划快照缺少完整到达时刻，请先更新该运营方时刻表");
   const calls=path.flatMap((id,i)=>pack.platforms[id]?.[0]===boardingStop?[i]:[]);
   if(calls.length>1&&!Number.isInteger(stopIndex))throw Error("本站经停多次，请重新选择具体发车时刻");
   const boarding=Number.isInteger(stopIndex)?(calls.includes(stopIndex)?stopIndex:-1):(calls[0]??-1);
   if(boarding<0||!(run[3][boarding]>=0)||path.length<2||run[3].length!==path.length)
     throw Error("本站没有这趟车的可乘车发时");
   const first=run[3][0];
   if(!Number.isInteger(first)||first<0)throw Error("缺少始发时刻，无法模拟");
   const toISO=value=>String(value||"").replace(/^(\d{4})(\d\d)(\d\d)$/,"$1-$2-$3");
   // Keep the operating day for real-time joins. A 25:00 departure is
   // 01:00 on the next calendar date in the timetable player.
   const startDays=Math.floor(first/86400),shift=startDays*1440;
   const serviceDate=date(toISO(pack.dates[index]),startDays);
   const stops=path.map((id,i)=>{
     const station=pack.stations[pack.platforms[id]?.[1]];
     if(!station||!Number.isFinite(station[1])||!Number.isFinite(station[2]))throw Error("计划停站缺少站点坐标");
     return {station:station[0],coordinate:[station[1],station[2]],
       arrival:Number.isInteger(arrivals[i])&&arrivals[i]>=0?Math.floor(arrivals[i]/60)-shift:null,
       departure:Number.isInteger(run[3][i])&&run[3][i]>=0?Math.floor(run[3][i]/60)-shift:null};
   });
   if(boarding>=stops.length-1||!stops.slice(boarding).every((s,i,list)=>
     (i===0||(s.arrival!=null&&s.arrival>list[i-1].departure))&&
     (i===list.length-1||(s.departure!=null&&(i===0||s.departure>=s.arrival)))))
     throw Error("所选区间缺少连续到发时刻，请换一个上车站或车次");
   return {id:`gtfs:${pack.provider}:${trip}:${day}`,serviceDate,timeZone:zone,train:String(run[5]||run[4]||trip),
     title:String(run[4]||""),origin:stops[0].station,destination:stops.at(-1).station,boarding,stops,
     provider:pack.provider,version:toISO(pack.version)};
 }
 function pointDistance(a,b){
   const c=Math.cos((a[0]+b[0])*Math.PI/360);
   return 111195*Math.hypot(a[0]-b[0],(a[1]-b[1])*c);
 }
 // Only consecutive relation members sharing an exact endpoint may form
 // a longer chain. Normal profile components remain separate.
 function orderedParts(parts,positions){
   if(!Array.isArray(positions)||positions.length!==parts.length||parts.length>5000)return [];
   const out=[],same=(a,b)=>a[0]===b[0]&&a[1]===b[1];
   let previous=-1,pair=null;
   for(let i=0;i<parts.length;i++){
     const rank=positions[i],part=parts[i];
     if(!Number.isSafeInteger(rank)||rank<0||rank<=previous||!Array.isArray(part)||part.length<2||
        part.some(p=>!Array.isArray(p)||p.length!==2||!p.every(Number.isFinite)||Math.abs(p[0])>85||Math.abs(p[1])>180))return [];
     if(rank!==previous+1)pair=null;
     previous=rank;
     const first=part[0],last=part.at(-1);
     if(pair&&pair.count===1&&!same(pair.tail,first)&&!same(pair.tail,last)&&
        (same(pair.line[0],first)||same(pair.line[0],last))){
       pair.line.reverse();pair.tail=pair.line.at(-1);
     }
     if(!pair||(!same(pair.tail,first)&&!same(pair.tail,last))){
       pair={line:part.slice(),count:1,tail:last};
       out.push(pair.line);
     }else{
       const forward=same(pair.tail,first);
       for(let k=1;k<part.length;k++)pair.line.push(part[forward?k:part.length-1-k]);
       pair.tail=pair.line.at(-1);pair.count++;
     }
   }
   return out;
 }
 function sameTrack(a,b){
   return a.legs.length===b.legs.length&&a.legs.every((leg,i)=>
     leg.length===b.legs[i].length&&leg.every((p,j)=>pointDistance(p,b.legs[i][j])<0.1));
 }
 function matchedRoute(profile,stops){
   if(!Array.isArray(stops)||stops.length<2||stops.some(s=>!Array.isArray(s.coordinate)||s.coordinate.length!==2||
       !s.coordinate.every(Number.isFinite)))return null;
   const options=[];
   const parts=profile?.parts||[];
   const lines=profile?.positions?orderedParts(parts,profile.positions):parts;
   for(const source of lines){
     if(!Array.isArray(source)||source.length<2||source.some(p=>!Array.isArray(p)||p.length!==2||!p.every(Number.isFinite)))continue;
     for(const reverse of [false,true]){
       const line=reverse?source.slice().reverse():source,offsets=[0];
       for(let i=1;i<line.length;i++)offsets.push(offsets.at(-1)+pointDistance(line[i-1],line[i]));
       if(!Number.isFinite(offsets.at(-1))||offsets.at(-1)<=0)continue;
       const candidates=stops.map(stop=>{
         const rows=[];
         for(let i=1;i<line.length;i++){
           const a=line[i-1],b=line[i],cos=Math.cos(stop.coordinate[0]*Math.PI/180),
             dx=(b[1]-a[1])*111195*cos,dy=(b[0]-a[0])*111195,
             px=(stop.coordinate[1]-a[1])*111195*cos,py=(stop.coordinate[0]-a[0])*111195,
             f=Math.max(0,Math.min(1,(px*dx+py*dy)/Math.max(1e-12,dx*dx+dy*dy))),
             point=[a[0]+(b[0]-a[0])*f,a[1]+(b[1]-a[1])*f],
             offset=offsets[i-1]+(offsets[i]-offsets[i-1])*f,
             distance=pointDistance(point,stop.coordinate);
           if(distance<=450)rows.push({point,offset,distance});
         }
         rows.sort((a,b)=>a.offset-b.offset);
         // Use the closest projection within each nearby run of segments,
         // keeping separate visits to the same stop on a loop.
         const local=[];
         for(let i=0;i<rows.length;i++){
           if(i===0||rows[i].offset-rows[i-1].offset>80)local.push(rows[i]);
           else if(rows[i].distance<local.at(-1).distance)local[local.length-1]=rows[i];
         }
         return local.slice(0,80);
       });
       if(candidates.some(a=>!a.length))continue;
       let states=candidates[0].map(row=>({row,cost:row.distance**2,chain:[row]}));
       for(let i=1;i<candidates.length;i++){
         const direct=pointDistance(stops[i-1].coordinate,stops[i].coordinate),next=[];
         for(const row of candidates[i]){
           let win=null;
           for(const prior of states){
             const length=row.offset-prior.row.offset;
             if(length<Math.max(80,direct*.72)||length>Math.max(1200,direct*5))continue;
             const cost=prior.cost+row.distance**2+(length-direct*1.15)**2*.0002;
             if(!win||cost<win.cost)win={row,cost,chain:[...prior.chain,row]};
           }
           if(win)next.push(win);
         }
         states=next;if(!states.length)break;
       }
       for(const state of states){
         const mean=Math.sqrt(state.cost/stops.length),maximum=Math.max(...state.chain.map(r=>r.distance)),
           score=mean+maximum*.25;
         if(maximum>350||mean>200||score>300)continue;
         const slice=(start,end)=>{
           if(end<=start)return[];
           const at=offset=>{
             let i=1;while(i<offsets.length-1&&offsets[i]<offset)i++;
             const span=offsets[i]-offsets[i-1],f=span?(offset-offsets[i-1])/span:0,a=line[i-1],b=line[i];
             return [a[0]+(b[0]-a[0])*f,a[1]+(b[1]-a[1])*f];
           };
           const first=at(start),points=[first];
           for(let i=1;i<offsets.length-1;i++)if(offsets[i]>start&&offsets[i]<end)points.push(line[i]);
           points.push(at(end));
           if(points.some((p,i)=>i&&pointDistance(points[i-1],p)>2000))return[];
           return points;
         };
         const legs=state.chain.slice(1).map((row,i)=>slice(state.chain[i].offset,row.offset));
         if(legs.some(part=>part.length<2))continue;
         const value={legs,matchedStops:state.chain.map(r=>r.point),
           maxStationOffsetMetres:Math.round(maximum),meanStationOffsetMetres:Math.round(mean),
           score,reversed:reverse};
         if(!options.some(a=>sameTrack(a,value))){
           options.push(value);
           options.sort((a,b)=>a.score-b.score);
           if(options.length>2)options.pop();
         }
       }
     }
   }
   if(options.length>1&&options[1].score-options[0].score<30)return null;
   return options[0]||null;
 }
 function startLabel(day,target){return day===target?"":"运营日 "+day}
 // GTFS Realtime: bounded, read-only wire reader. Ignore extensions except
 // documented TripUpdate, stop IDs and optional platform, never infer run identity.
 function wire(a){
   let i=0,values=[];
   function number(){
     let v=0;
     for(let j=0;j<10;j++){
       if(i>=a.length)throw Error("实时消息截断");
       const b=a[i++];if(j<7)v+=(b&127)*2**(7*j);
       if(!(b&128))return v;
     }
     throw Error("实时数值过长");
   }
   while(i<a.length){
     const tag=number(),id=tag>>3,t=tag&7;
     if(id<1||values.length>100000)throw Error("实时字段错误");
     if(t===0){values.push([id,number()]);continue;}
     const len=t===2?number():t===5?4:t===1?8:-1;
     if(len<0||i+len>a.length)throw Error("实时资料不完整");
     if(t===2)values.push([id,a.subarray(i,i+len)]);
     i+=len;
   }
   return values;
 }
 const dict=a=>Object.fromEntries(wire(a));
 function ascii(v){
   if(!v||v.length>512)return "";
   return String.fromCharCode(...v);
 }
 function realtime(rows,raw,now){
   let bytes=raw;
   if(typeof raw==="string"){
     bytes=new Uint8Array(raw.length);
     for(let i=0;i<raw.length;i++)bytes[i]=raw.charCodeAt(i);
   }
   const feed=wire(bytes),head=dict(feed.find(([k])=>k===1)[1]);
   if(head[2]===1||!head[3]||now-head[3]*1000>900000||head[3]*1000>now+120000)throw Error("实时数据过期或仅有增量");
   const lookup=new Map();
   for(const row of rows){const k=row.id+"/"+row.day;if(!lookup.has(k))lookup.set(k,[]);lookup.get(k).push(row)}
   for(const [k,v]of feed){
     if(k!==2)continue;
     const entity=dict(v);if(!entity[3]||entity[2])continue;
     const update=wire(entity[3]),obj=Object.fromEntries(update);if(!obj[1])continue;
     const trip=dict(obj[1]),group=lookup.get(ascii(trip[1])+"/"+ascii(trip[3]));
     if(!group||trip[5]&&ascii(trip[5])!==group[0].routeID)continue;
     if(obj[4]&&Math.abs(now-obj[4]*1000)>900000)continue;
     if(trip[4]===3||trip[4]===7){for(const r of group){r.status="已取消";delete r.estimate}continue;}
     if(trip[4])continue;
     for(const [f,b]of update){
       if(f!==2)continue;
       const stop=dict(b),id=ascii(stop[4]);
       for(const r of group){
         if(!r.unique||r.stop!==id||r.status==="已取消")continue;
         if(stop[5]===1){r.status="跳站";delete r.estimate;continue;}
         if(stop[5]||!stop[3]||r.status==="跳站")continue;
         const dep=dict(stop[3]),estimate=dep[2]?dep[2]*1000:dep[1]!=null?r.planned+(dep[1]|0)*1000:null;
         if(estimate&&Math.abs(estimate-r.planned)<12*3600000){r.estimate=estimate;r.status="预计";}
       }
     }
   }
   return head[3]*1000;
 }
 function amtrak(rows,body,m,now){
   const trains=Object.values(body).flat().filter(t=>t.providerShort==="AMTK"&&Math.abs(now-Date.parse(t.updatedAt))<900000&&(!t.lastValTS||Math.abs(now-Date.parse(t.lastValTS))<900000));
   for(const t of trains){
     for(const s of t.stations||[]){
       if(s.code!==m.code||!s.schDep||s.bus)continue;
       const matches=rows.filter(r=>r.no===String(t.trainNum)&&Math.abs(r.planned-Date.parse(s.schDep))<60000);
       if(matches.length!==1)continue;
       const r=matches[0];
       if(s.status==="Cancelled"||s.status==="Canceled"||t.trainState==="Cancelled")r.status="已取消";
       else if(s.status==="Departed"&&s.dep){r.estimate=Date.parse(s.dep);r.status="已发";}
       else if(["Enroute","Station"].includes(s.status)&&s.dep){r.estimate=Date.parse(s.dep);r.status="预计";}
     }
   }
   return Math.max(...trains.map(t=>Date.parse(t.updatedAt)),0);
 }
 function gb(raw,m,now){
   const script=raw.match(/<script\b[^>]*\bid="__NEXT_DATA__"[^>]*>([\s\S]*?)<\/script>/);
   if(!script)throw Error("英国车站页格式变化");
   const page=JSON.parse(script[1]).props.pageProps.liveTrainsState.queries[0].state.data.pages[0];
   if(page.departureStation.crs!==m.code)throw Error("英国站码不一致");
   if(!(Math.abs(now-Date.parse(page.generatedAt))<=900000))throw Error("英国站牌已过期");
   return page.services.filter(r=>r.serviceType?.mode==="Train"&&r.departureInfo?.scheduled).map(r=>{
     const t=r.departureInfo,st=r.status?.status;
     const status=r.isCancelled||st==="Cancelled"?"已取消":t.actual?"已发":st==="Delayed"?"延误":st==="OnTime"?"按时":"计划";
     const info=[status,status==="已取消"?"":t.actual?"实际 "+t.actual.slice(11,16):t.estimated?"预计 "+t.estimated.slice(11,16):"",r.platform?"站台 "+r.platform:"",r.status?.cancel?.description];
     return fields(stamp(Date.parse(t.scheduled),m.zone),r.trainUid?"UID "+r.trainUid:r.operator.code,r.destination.map(s=>s.locationName).join(" / "),r.operator.name,info.filter(Boolean).join(" · "),{id:r.rid,status});
   });
 }
 function de(body,m,now){
   if(body.departures?.some(r=>r.sched_departure)){
     const result=[];
     for(const r of body.departures){
       if(!r.sched_departure || !r.train_no || !r.type || Math.abs(r.sched_departure*1000-now)>43200000)continue;
       const code=String(r.station_eva||r.station_uic||"");
       const group={"8011160":["8098160","8089522","8089021"],"8000105":["8098105"],"8000261":["8098261","8098262","8098263"]};
       if(code!==m.code&&!group[m.code]?.includes(code))continue;
       const when=stamp(r.sched_departure*1000,m.zone);
       const delay=r.departure_delay;
       const canceled=r.departure_is_cancelled===1||r.departure_is_cancelled===true;
       const status=canceled?"已取消":!r.departure_has_realtime||!Number.isFinite(delay)?"计划":delay===0?"预计按时":delay>0?"预计晚 "+delay+" 分钟":"预计早 "+(-delay)+" 分钟";
       const service=[r.line_no&&r.line_no!==r.type?r.line_no:"",r.type,r.train_no].filter(Boolean).join(" ");
       const detail=[status,code!==m.code?r.station+" · "+code:"",r.platform?"站台 "+r.platform:"",r.operator?"承运代码 "+r.operator:"",r.route_post_incomplete?"经停资料不全":""].filter(Boolean).join(" · ");
       result.push(fields(when,service,r.route_end||r.sched_route_end,"",detail,{no:String(r.train_no),line:r.type+" "+r.train_no,
         origin:r.route_start||"",via:r.route_post||[],status,id:r.raw_id}));
     }
     return result;
   }
   if(body.departures?.some(r=>r.scheduledDeparture))throw Error("德国站牌没有带日期的发车记录");
   if(!Array.isArray(body.departures))throw Error("站牌格式变化");
   return [];
 }
 function jrList(raw,m){
   const list=[];
   for(const [,line,direction,rest] of raw.matchAll(/<tr>\s*<th>([^<]+)<\/th>\s*<td>([^<]+)<\/td>([\s\S]*?)<\/tr>/g)){
     for(const [,group,part] of rest.matchAll(/<td class="(weekday|holiday)"><a href="\.\.\/(\d{4}\/timetable\/tt\d{4}\/\d+\.html)"/g)){
       if(!part.includes("/tt"+m.code+"/"))continue;
       list.push({name:line+" · "+(group==="weekday"?"工作日":"周末及节假日")+" · "+direction,url:"https://timetables.jreast.co.jp/"+part});
     }
   }
   return list;
 }
 function page(raw,m,pack,now,offset=0){
   const result={departures:[],notes:[],options:[],routes:[]},today=stamp(now,m.zone).slice(0,10),selected=date(today,offset);
   const link=(name,url)=>result.options.push({name,url});
   const kind=m.kind;
   if(offset!==0&&!pack.stations)return result;
   if(kind==="gb")link("National Rail · "+m.name,url(m));
   if(kind==="de")link("DBF · "+m.name,"https://dbf.finalrewind.org/"+m.code);
   if(kind==="jr"){
     link("JR 东日本 · "+m.name+"站时刻表",url(m));
     link("运行公告 · JR 东日本","https://www.jreast.co.jp/");
   }
   if(kind==="fr")link("SNCF · 运营方网站","https://www.sncf-connect.com/");
   if(kind==="nl")link("NS · 当日运行公告","https://www.ns.nl/en/travel-information/current-situation-on-the-tracks/");
   if(kind==="us")link("Amtrak · 列车运行查询","https://www.amtrak.com/train-status");
   let rows=pack.stations?timetable(m,pack,now,offset):[],updated=0;
   if(raw!=null&&offset===0)try{
     if(kind==="fr"||kind==="nl")updated=realtime(rows,raw,now);
     if(kind==="us")updated=amtrak(rows,typeof raw==="string"?JSON.parse(raw):raw,m,now);
     if(kind==="gb")rows=gb(raw,m,now);
     if(kind==="de")rows=de(typeof raw==="string"?JSON.parse(raw):raw,m,now);
     if(kind==="jr"){
       if(!raw.includes(m.name+"駅")||!raw.includes("/timetable/list"+m.code+".html"))throw Error("JR 站名或编号发生变化");
       result.options.push(...jrList(raw,m));
     }
   }catch(e){result.notes.push(e.message)}
   if(kind==="jr"&&raw!=null&&result.options.length===2)result.notes.push("未解析出本站时刻表，请查看运营方页面。");
   if(kind==="jr")result.notes.push("选择线路、方向和具体列车，再核对当日运行日历。");
   if(kind==="de")result.notes.push("IRIS 未提供生成时间。以下为查询时收到的近期出发，承运代码按原值显示。");
   if(kind==="gb")result.notes.push("UID 为英国列车运行计划标识。站牌只列近期班次。");
   const hits=rows.filter(r=>r.status).length;
   if(kind==="us"&&raw!=null&&!updated)result.notes.push("未取得 15 分钟内的 Amtrak 追踪记录。");
   for(const r of rows){
     if(!r.planned)continue;
     const estimate=r.estimate?stamp(r.estimate,m.zone):"";
     const delta=Math.round((r.estimate-r.planned)/minute);
     r.detail=[r.status||"计划",estimate&&(estimate.slice(0,10)===selected?estimate.slice(-5):estimate),
       delta>0?"晚 "+delta+" 分钟":delta<0?"早 "+(-delta)+" 分钟":"",r.platform?"计划站台 "+r.platform:"",r.base].filter(Boolean).join(" · ");
   }
   const localNow=stamp(now,m.zone);
   const priority=r=>offset===0&&r.when<localNow&&!(r.estimate>=now)?1:0;
   result.departures=rows.sort((a,b)=>priority(a)-priority(b)||(a.when<b.when?-1:a.when>b.when?1:0));
   for(const r of result.departures){
     const bits=r.detail.split(" · ");
     r.badge=bits.shift()||"计划";
     if(!r.status&&r.planned)r.badge="计划";
     r.note=bits.join(" · ");
   }
   if(offset===0&&rows.some(r=>r.planned))result.notes.push("按本站日期排列，已过时刻排在后面。仅有计划的班次未核实当天运行状态。");
   if(!pack.stations&&kind!=="jr"&&raw!=null&&!rows.length)result.notes.push("站牌未返回可用班次，请查看来源。");
   result.notes.unshift(sources[kind]+" · "+m.name+" · "+m.code+" · "+(pack.stations?selected+" · "+hits+" 条有运行更新":"查询于 "+stamp(now,m.zone))+(updated?" · 数据 "+stamp(updated,m.zone):""));
   if(pack.stations){
     const last=pack.valid[1];
     if(selected.replaceAll("-","")>last||selected.replaceAll("-","")<pack.valid[0]){result.departures=[];result.notes.push("本地计划表已超出覆盖日期，需要更新。");}
     else if(!rows.length)result.notes.push("当天没有匹配的上车记录，不能据此判断停运。");
   }
   return result;
 }

 function jrOperator(line){
   if(/東海道・山陽新幹線|東海道新幹線/.test(line))return "JR 东海（本站区段）";
   if(/北海道新幹線|北陸新幹線/.test(line))return "";
   if(/東北新幹線|山形新幹線|秋田新幹線|上越新幹線|山手線|中央線|京浜東北線|総武線|上野東京ライン|京葉線|成田エクスプレス/.test(line))return "JR 东日本";
   return "";
 }
 function jrPage(raw,m,link,now){
   const out={departures:[],notes:[],options:[],routes:[]},when=stamp(now,m.zone),today=when.slice(0,10);
   const base="https://timetables.jreast.co.jp/",version=link.url.slice(base.length,base.length+4);
   if(!/^https:\/\/timetables\.jreast\.co\.jp\/\d{4}\/(timetable\/tt\d{4}\/\d+|train\/\d{3}\/\d+)\.html$/.test(link.url))throw Error("JR 链接格式异常");
   if(!raw.includes('href="'+link.url+'"'))throw Error("时刻表版次或页面地址已变化");
   if(link.url.includes("/timetable/")){
     if(!raw.includes(m.name+"駅"))throw Error("JR 站名未核实");
     const labels={};
     for(const [,category,block]of raw.matchAll(/var legend_(train|dest) = \{([\s\S]*?)\};/g)){
       const d=labels[category]={};
       for(const [,key,name] of block.matchAll(/'([^']+)':\{text:'([^']+)'/g))d[key]=name;
     }
     const line=link.name.split(" · ")[0];
     for(const [,hour,block]of raw.matchAll(/<tr id="time_(\d+)">([\s\S]*?)<\/tr>/g)){
       for(const [,train,dest,misc,part,mm] of block.matchAll(/<div class="timetable_time" data-train="([^"]*)" data-dest="([^"]*)" data-misc="([^"]*)">(?:(?!<\/div>)[\s\S])*?href="\.\.\/\.\.\/(train\/\d{3}\/\d+\.html)"[^>]*>\s*<span class="minute">(?:<span class="sp">)?(\d\d)/g)){
         const resolve=(s,k)=>s.split(",").map(v=>labels[k]?.[v]||v).join("・");
         const service=resolve(train,"train")||line;
         const at=hour.padStart(2,"0")+":"+mm;
         out.options.push({name:at+" · "+service+" → "+resolve(dest,"dest")+(misc?" "+misc:""),url:base+version+"/"+part});
       }
     }
     if(!out.options.length)throw Error("未能解析发车时间，请使用原站链接");
     out.notes.push(link.name,"选择具体列车核对今天的运行日。标记 ◆ 的车次并非每日开行。");
   }else{
     const train=raw.match(/<th>列車名<\/th>\s*<td[^>]*>\s*([^<]+)<\/td>/)?.[1]?.trim();
     const no=raw.match(/<th>列車番号<\/th>\s*<td[^>]*>\s*([^<]+)<\/td>/)?.[1]?.trim();
     const ok=new Set(),available=new Set();
     for(const [,y,mo,b] of raw.matchAll(/<caption>(\d{4})年(\d+)月<\/caption>([\s\S]*?)<\/table>/g)){
       for(const [,klass,d]of b.matchAll(/<td class="([^"]+)">\s*<span[^>]*>\s*(\d+)\s*<\/span>/g)){
         const day=y+"-"+mo.padStart(2,"0")+"-"+d.padStart(2,"0");
         if(klass==="ok")ok.add(day);
         if(klass!=="invalid")available.add(day);
       }
     }
     const calls=[];
     for(const [,block] of raw.matchAll(/<tr class="time">([\s\S]*?)<\/tr>/g)){
       const s=block.match(/list(\d+)\.html">([^<]+)<\/a>/),a=block.match(/(\d\d:\d\d)\s*発/),b=block.match(/(\d\d:\d\d)\s*着/);
       if(s&&(a||b))calls.push({id:s[1],name:s[2],dep:a?.[1],arr:b?.[1]});
     }
     const i=calls.findIndex(s=>s.id===m.code&&s.dep);
     if(!no||i<0)throw Error("未核实本站发车时刻或列车编号");
     let shift=0;
     for(let j=1;j<=i;j++)if((calls[j].dep||calls[j].arr)<(calls[j-1].dep||calls[j-1].arr))shift++;
     const origin=date(today,-shift),runs=ok.has(origin);
     const status=runs?"当日计划开行":available.has(origin)?"当日无此运行计划":"日历未覆盖当天";
     const via=calls.slice(i+1).map(s=>s.name+" "+(s.arr||s.dep));
     out.notes.push(status+" · 日本当地运营日 "+origin+" · 未接入该车实时到发");
     out.departures.push(fields((runs?today:"时刻表")+" "+calls[i].dep,[train,no].filter(Boolean).join(" "),calls.at(-1).name,jrOperator(link.line||""),status+" · "+(link.line||"JR 东日本时刻表"),{via,line:link.line,no,origin:calls[0].name,status}));
   }
   return out;
 }
 function planFor(p,catalog,instant=Date.now(),offset=0){
   const kind=area(p);
   if(!kind)return null;
   const m=match(p,catalog,kind);
   if(!m)return null;
   const target=date(stamp(instant,m.zone).slice(0,10),offset);
   return {...m,target,url:url(m)};
 }
 function stationLinks(p,board,services){
   // A candidate is only a navigation aid. Never convert it into a delay or operator claim.
   const text=v=>norm(v).replace(/(hbf|hauptbahnhof|centraal|central|駅|站)$/,"");
   const number=v=>String(v||"").replace(/^0+/,"").toUpperCase();
   for(const d of board.departures){
     const dest=text(d.to),org=text(d.operator);
     const candidates=[];
     for(const r of services){
       if(!r.to||!dest||text(r.to)!==dest)continue;
       if(org&&r.operator&&!r.operator.split(";").some(v=>text(v)===org))continue;
       const ids=r.ref.split(" / ").map(number);
       if(!ids.some(id=>id&&[d.line,d.service].some(q=>q&&number(q)===id)))continue;
       candidates.push(r.id);
     }
     d.relations=[...new Set(candidates)];
   }
   return board;
 }
 function region(p){
   const kind=area(p);
   if(!kind)return "";
   return ["us","fr","nl"].includes(kind)?kind:"stations";
 }
 function parseBoard(m,pack,raw,now,offset,link){
   const b=link?jrPage(raw,m,link,now):page(raw,m,pack,now,offset);
   if(link)b.options.unshift({name:"JR 东日本原页",url:link.url,external:true});
   return b;
 }
 function serviceInfo(m,pack,raw,now,offset,link){
   return JSON.stringify(parseBoard(m,pack,raw,now,offset,link));
 }

 const direct="https://traininfo.jr-central.co.jp/shinkansen/var/train_info/";
 const home="https://traininfo.jr-central.co.jp/shinkansen/pc/en/index.html";
 const jst="Asia/Tokyo";
 function extra(p,pack){
   if(area(p)!=="jr"||["tram","subway","tram_stop","monorail"].includes(p.mode))return null;
   const q=(p.alias||[]).concat(p.name).map(norm);
   const stop=pack.tokaido?.find(([n,y,x])=>q.includes(norm(n))&&Math.hypot(p.lat-y,(p.lon-x)*.82)<.006);
   if(stop){
      const [name,lat,lon,code]=stop;
      return {name,code,kind:"central",zone:jst,urls:["1","2"].filter(b=>!(b==="1"&&code==="1")&&!(b==="2"&&code==="15")).map(b=>direct+"departure_info_"+code+"_"+b+".json")};
   }
   return null;
 }
 function central(m,raw,pack,now){
   const board={departures:[],options:[{name:"JR 东海 · 东海道新干线运行信息",url:home,external:true}],notes:[]};
   if(!raw){board.notes.push("JR 东海 · 东海道新干线 · "+m.name);return board;}
   const arr=Array.isArray(raw)?raw:[raw];
   for(const d of arr){
     const info=(typeof d==="string"?JSON.parse(d):d)?.departureInfo;
     if(!info?.datetime||Math.abs(now-info.datetime*1000)>900000) {board.notes.push("东海道新干线站牌未更新，未采用旧状态。");continue}
     const when=stamp(info.datetime*1000,jst),date0=Number(when.slice(11,13))<3?date(when.slice(0,10),-1):when.slice(0,10);
     board.notes.push("JR 东海 · "+m.name+" · 站牌 "+when+"（日本时间）");
     for(const row of info.data){
       const type=pack.train[row.train],to=pack.stationsJP[row.terminalStation];
       if(!type||!to||!["6","1","2","10","11"].includes(String(row.train))||!Number.isInteger(row.departureTime)||row.departureTime<0||row.departureTime>1600)continue;
       const t=start(date0,jst)+row.departureTime*minute;
       const status=String(row.stopInfo)==="1"?"停运":row.partialSuspensionFlag||String(row.stopInfo)==="2"?"部分区间停运":row.departureFlag||row.expactation===3?"已发":row.undecidedTimeFlag?"时间未定":
         row.expactation===1?"预计晚 "+row.delay.join("–")+" 分钟":row.expactation===2?"预计晚约 "+row.delay[0]+" 分钟":"计划";
       const via=(row.stations||[]).map(i=>pack.stationsJP[i]).filter(Boolean);
       board.departures.push(fields(stamp(t,jst),type+" "+row.trainNumber+"号",to,"JR 东海（本站区段）",[status,row.track?"站台 "+row.track:""].filter(Boolean).join(" · "),
         {status,via,line:"東海道新幹線",description:"东海道新干线 · 本站所属区段",no:row.trainNumber}));
     }
   }
   board.notes=[...new Set(board.notes)];
   const order=r=>r.status==="已发"?1:0;
   board.departures.sort((a,b)=>order(a)-order(b)||a.when.localeCompare(b.when));
   return board;
 }
 function advisory(p){
   const [y,x]=[p.lat,p.lon];
   if(area(p)!=="jr")return null;
   const region=(a,b,c,d)=>a<=y&&y<=c&&b<=x&&x<=d;
   if(region(34.2,134.5,35.7,136.45))return {name:"JR 西日本 · 近畿地区运行公告",url:"https://global.trafficinfo.westjr.co.jp/en/kansai"};
   if(region(33.42,130.29,34.91,135.54))return {name:"JR 西日本 · 山阳新干线公告",url:"https://global.trafficinfo.westjr.co.jp/en/sanyo"};
   if(y>=41.3)return {name:"JR 北海道 · 运行公告",url:"https://www3.jrhokkaido.co.jp/webunkou/index_en.html"};
   if(region(30,129,34,132))return {name:"JR 九州 · 运行公告",url:"https://www.jrkyushu.co.jp/trains/info/"};
   if(region(32.6,132.1,34.4,134.83))return {name:"JR 四国 · 运行公告",url:"https://www.jr-shikoku.co.jp/info/"};
   if(region(35.15,138.5,37.2,141))return {name:"关东地区 · 线路运行公告",url:"https://transit.yahoo.co.jp/diainfo/area/4"};
   return null;
 }
 function related(p,pack,now,raw){
   const m=extra(p,pack),notice=advisory(p);
   const result=m?central(m,raw,pack,now):{departures:[],notes:[],options:[]};
   if(!m&&!pack.jr.some(r=>r[0]===p.name)&&p.lat>=35.2&&p.lat<=41.3&&p.lon>=137.8&&p.lon<=142.3&&/^[\p{L}\p{N}ー・]{1,45}$/u.test(p.name))
     result.options.push({name:"按原站名查 JR 东日本时刻表",url:"https://timetables.jreast.co.jp/cgi-bin/st_search.cgi?mode=0&ekimei="+encodeURIComponent(p.name),external:true});
   if(notice)result.options.push({...notice,external:true});
   return result;
 }

 return {extra,related,advisory,central,region,parseBoard,serviceInfo,area,match,stamp,start,url,page,timetable,journey,matchedRoute,orderedParts,sameTrack,
   jrList,wire,realtime,amtrak,jrPage,planFor,stationLinks};
})();
