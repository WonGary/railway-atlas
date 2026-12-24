// Shared by Web and the native JavaScriptCore bridge. No remote programs are executed.
globalThis.RailOperations=(()=>{
 const key=s=>String(s||"").normalize("NFKC").toLowerCase().replace(/[\s.,'’_–\-／/()]/g,"").replace(/(station|駅|站)$/,"");
 const clean=v=>String(v??"").slice(0,180).trim();
 const box=(p,s,w,n,e)=>p.lat>=s&&p.lat<=n&&p.lon>=w&&p.lon<=e;
 const distance=(p,y,x)=>111195*Math.hypot(p.lat-Number(y),(p.lon-Number(x))*Math.cos(p.lat*Math.PI/180));
 const clock=(unix,zone)=>new Intl.DateTimeFormat("sv-SE",{timeZone:zone,year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",hourCycle:"h23"}).format(new Date(unix*1000));
 const nameMatch=(p,...values)=>{
   const names=new Set([p.name,...(p.alias||[])].map(key).filter(Boolean));
   return values.filter(Boolean).flatMap(v=>v.split(/[;/]/)).some(v=>names.has(key(v)));
 };
 const osmID=/^(node|way|relation)\/[1-9]\d{0,15}$/;
 function calendarActive(c,day,weekday){
   const override=c[3][day];
   return override!==undefined?override==="1":c[0]<=day&&day<=c[1]&&c[2][weekday]==="1";
 }
 function local(p,data){
   const time=p.now??Date.now();
   const out={agency:p.op||"",identity:p.name,departures:[],routes:[],sources:[],notes:[],options:[]};
   const nearby=data.catalog.filter(([,code,name,b])=>box(p,...b)).map(([id,code,name,b,rt,official])=>{
     const exact=key(name).length>2&&[p.op,...(p.operators||[])].some(op=>key(op)===key(name));
     const rail=/rail|tram|metro|train|bahn|chemin de fer|ferrov|treno|tren |renfe|sncf|express|transit|amtrak|鉄道|電鉄|铁路|鐵路|地铁|地鐵|捷運|地下鉄|JR東|JR西/i.test(name);
     return {id,code,name,exact,rail,official,kind:["计划",...rt.map(k=>({sa:"公告",tu:"班次更新",vp:"车辆位置"})[k])].join(" · "),area:(b[2]-b[0])*(b[3]-b[1])};
   }).sort((a,b)=>Number(b.exact)-Number(a.exact)||Number(b.rail)-Number(a.rail)||a.area-b.area);
   out.sources=nearby.filter(i=>i.rail||i.exact).slice(0,12);
   if(!out.sources.length)out.sources=nearby.slice(0,4);
   for(const feed of data.jp){
     const match=new Set(Object.entries(feed.stops).filter(([,s])=>nameMatch(p,s[0],...(s[3]||[]))&&distance(p,s[1],s[2])<=350).map(([id])=>id));
     if(!match.size)continue;
     const midnight=Math.floor((time+32400000)/86400000)*86400000-32400000;
     const dayLabel=new Date(midnight+32400000).toISOString().slice(0,10);
     let valid=false,matched=0;
     for(let delta=-1;delta<=1;delta++){
       const dayMS=midnight+delta*86400000,d=new Date(dayMS+32400000),day=d.toISOString().slice(0,10).replaceAll("-","");
       for(const [service,line,no,to,pattern,seconds] of feed.trips){
         const calls=feed.patterns[pattern];
         const cal=feed.calendar[service];
         if(cal[0]<=day&&day<=cal[1]||cal[3][day])valid=true;
         if(!calendarActive(cal,day,d.getUTCDay()))continue;
         for(let i=0;i<calls.length-1;i++){
           if(!match.has(calls[i])||seconds[i]<0)continue;
           const unix=dayMS+seconds[i]*1000;
           if(!Number.isFinite(unix)||unix<time||unix>=time+86400000)continue;
           matched++;
           const dt=new Date(unix+32400000).toISOString();
           out.departures.push({when:dt.slice(0,10)+" "+dt.slice(11,16),service:[line,no].filter(Boolean).join(" "),to,operator:feed.company,detail:"计划 · 日本当地时间 · 经停 "+calls.slice(i+1).map(id=>feed.stops[id][0]).join("、")});
         }
       }
     }
     out.notes.push(feed.company+" · GTFS · "+dayLabel+" 起 24 小时"+(!valid?"，资料已超出有效期":matched?"":"，未查到可上车班次")+" · CC BY 4.0");
     out.options.push({name:feed.company+" · 官网",url:feed.site});
     out.options.push({name:"时刻表许可及署名 · CC BY 4.0",url:feed.license});
   }
   out.departures.sort((a,b)=>a.when.localeCompare(b.when));
   return out;
 }
 const prefix="PREFIX k:<https://www.openstreetmap.org/wiki/Key:> PREFIX geo:<http://www.opengis.net/ont/geosparql#> PREFIX osm:<https://www.openstreetmap.org/> ";
 const qlink=q=>"https://qlever.dev/api/osm-planet?query="+encodeURIComponent(prefix+q);
 function nearbyQuery(p){
   const w=p.lon-.007,e=p.lon+.007,s=p.lat-.005,n=p.lat+.005;
   const polygon=[[w,s],[e,s],[e,n],[w,n],[w,s]].map(a=>a.join(" ")).join(",");
   return qlink(STATION_QUERY.replace("BOX",polygon));
 }
 const STATION_QUERY="PREFIX geof:<http://www.opengis.net/def/function/geosparql/>\nSELECT DISTINCT ?st ?n ?nameEN ?local ?op ?uic ?crs ?net ?pt ?category ?ptCoord WHERE {\n VALUES ?pt { \"station\" \"halt\" \"tram_stop\" }\n ?st k:railway ?pt; k:name ?n; geo:hasGeometry/geo:asWKT ?shape .\n FILTER geof:sfIntersects(\"POLYGON((BOX))\"^^geo:wktLiteral, ?shape)\n BIND(geof:centroid(?shape) AS ?ptCoord)\n OPTIONAL {?st k:operator ?op} OPTIONAL {?st k:network ?net} OPTIONAL {?st k:uic_ref ?uic}\n OPTIONAL {?st <https://www.openstreetmap.org/wiki/Key:name:en> ?nameEN}\n OPTIONAL {?st <https://www.openstreetmap.org/wiki/Key:name:zh> ?local}\n OPTIONAL {?st <https://www.openstreetmap.org/wiki/Key:ref:crs> ?crs}\n OPTIONAL {?st k:station ?category}\n} LIMIT 120\n";
 const SERVICE_QUERY="PREFIX m:<https://www.openstreetmap.org/relation/>\nSELECT DISTINCT ?r ?kind ?name ?ref ?op ?net ?from ?to ?via ?frequency ?period WHERE {\n { VALUES ?member { <https://www.openstreetmap.org/STATION_ID> } } UNION {\n ?area k:public_transport \"stop_area\";m:member/m:member_id <https://www.openstreetmap.org/STATION_ID>; m:member/m:member_id ?member .\n }\n ?r m:member ?entry; k:route ?kind . ?entry m:member_id ?member; m:member_role ?role .\n FILTER(REGEX(STR(?role),\"^(stop|platform)(_|$)|^$\"))\n VALUES ?kind {\"train\" \"light_rail\" \"subway\" \"tram\" \"monorail\" \"funicular\"}\n OPTIONAL {?r k:name ?name} OPTIONAL {?r k:ref ?ref}\n OPTIONAL {?r k:operator ?op} OPTIONAL {?r k:network ?net}\n OPTIONAL {?r k:from ?from} OPTIONAL {?r k:to ?to} OPTIONAL {?r k:via ?via}\n OPTIONAL {?r k:interval ?frequency} OPTIONAL {?r k:opening_hours ?period}\n} LIMIT 201\n";
 function next(p,kind){
   if(!Number.isFinite(p.lat)||!Number.isFinite(p.lon)||!box(p,-85,-180,85,180))return null;
   if(kind==="station")return nearbyQuery(p);
   if(kind==="services"&&osmID.test(p.id))return qlink(SERVICE_QUERY.replaceAll("STATION_ID",p.id));
   if(kind==="ch")return "https://transport.opendata.ch/v1/locations?x="+p.lat+"&y="+p.lon+"&type=station";
   if(kind==="chBoard"&&/^\d{6,10}$/.test(p.code))return "https://transport.opendata.ch/v1/stationboard?id="+p.code+"&limit=15&transportations%5B%5D=train";
   if(kind==="be")return "https://api.irail.be/v1/stations?format=json&lang=en";
   if(kind==="beBoard"&&/^BE\.NMBS\.\d+$/.test(p.code))return "https://api.irail.be/v1/liveboard?id="+p.code+"&lang=en&format=json&arrdep=departure&alerts=true";
   if(kind==="ma")return "https://api-v3.mbta.com/stops?filter%5Blatitude%5D="+p.lat+"&filter%5Blongitude%5D="+p.lon+"&filter%5Bradius%5D=0.006&filter%5Broute_type%5D=2";
   if((kind==="maBoard"||kind==="maPlan")&&/^[A-Za-z0-9_-]+$/.test(p.code))return "https://api-v3.mbta.com/"+(kind==="maBoard"?"predictions":"schedules")+"?filter%5Bstop%5D="+p.code+"&filter%5Broute_type%5D=2&include=trip,route&page%5Blimit%5D=30"+(kind==="maPlan"?"&filter%5Bmin_time%5D="+encodeURIComponent(clock(Date.now()/1000,"America/New_York").slice(-5))+"&sort=departure_time":"");
   return null;
 }
 function tasks(p){
   const out=[osmID.test(p.id)?"services":"station"];
   if(box(p,45.80,5.91,47.82,10.5))out.push("ch");
   if(box(p,49.49,2.53,51.51,6.41))out.push("be");
   if(box(p,41.55,-72.1,43,-70.2))out.push("ma");
   return out;
 }
 function rows(json){
   return json.results.bindings.map(row=>Object.fromEntries(Object.entries(row).map(([k,v])=>[k,clean(v.value)])));
 }
 function parse(p,kind,body){
   const out={routes:[],departures:[],notes:[],candidates:[],next:"",code:"",identity:"",agency:""};
   const now=(p.now??Date.now())/1000;
   if(kind==="station"){
     const items=[];
     for(const v of rows(body)){
       const pt=/^POINT\(([-.\d]+) ([-.\d]+)\)$/.exec(v.ptCoord);
       const id=v.st.replace("https://www.openstreetmap.org/","");
       if(!pt||!osmID.test(id)||v.pt==="tram_stop"&&p.mode!=="tram"&&p.mode!=="tram_stop")continue;
       const d=distance(p,pt[2],pt[1]);if(d>450)continue;
       items.push({name:v.n,id,d:Math.round(d),op:v.op||"",mode:v.category||v.pt,uic:v.uic||"",lat:+pt[2],lon:+pt[1],alias:[v.nameEN,v.local].filter(Boolean),matched:nameMatch(p,v.n,v.nameEN,v.local)});
     }
     items.sort((a,b)=>a.d-b.d);
     const matches=items.filter(v=>v.matched&&(v.d<160||v.uic&&v.uic===p.uic)&&
        (["subway","tram","light_rail"].includes(p.mode)?v.mode===p.mode:!["subway","tram","light_rail"].includes(v.mode)));
     if(matches.length===1){out.match=matches[0];out.next="services";}
     else out.candidates=items.slice(0,12);
     if(!items.length)out.notes.push("未匹配到车站，请保留原站名核对。");
   }else if(kind==="services"){
     const unique=new Map();
     for(const v of rows(body)){
       const id=v.r.replace("https://www.openstreetmap.org/","");
       if(!/^relation\/[1-9]\d{0,15}$/.test(id))continue;
       const name=v.name||[v.ref,v.from,v.to].filter(Boolean).join(" · ")||id;
       const merge=(a,b)=>[...new Set([a,b].filter(Boolean))].join(" / ");
       const prev=unique.get(id);
       unique.set(id,{id,name,ref:merge(prev?.ref,v.ref),operator:merge(prev?.operator,v.op),network:merge(prev?.network,v.net),mode:v.kind,from:v.from||"",to:v.to||"",via:v.via||"",period:v.period||"",interval:v.frequency||""});
     }
     out.routes=[...unique.values()].slice(0,200).sort((a,b)=>a.operator.localeCompare(b.operator)||a.name.localeCompare(b.name));
     if(!out.routes.length)out.notes.push("未查到本站或同站区的客运线路关系。");
     if(unique.size>200)out.notes.push("线路较多，仅列出 200 项。");
   }else if(["ch","be","ma"].includes(kind)){
     const candidates=kind==="ch"?body.stations.filter(s=>s.icon==="train").map(s=>[s.id,s.name,s.coordinate?.x,s.coordinate?.y]):
       kind==="be"?body.station.map(s=>[s.id,s.name,s.locationY,s.locationX,s.standardname]):
       body.data.map(r=>[r.id,r.attributes.name,r.attributes.latitude,r.attributes.longitude]);
     const matched=candidates.filter(([id,name,y,x,alt])=>distance(p,y,x)<=450&&(nameMatch(p,name,alt)||(kind==="ch"&&p.uic&&p.uic===id)));
     if(matched.length===1){out.code=matched[0][0];out.next=kind+"Board";out.identity=matched[0][1];}
     else out.notes.push("当地班次接口未能唯一匹配本站。");
   }else if(kind==="chBoard"){
     if(body.station?.id!==p.code)throw Error("返回站点不一致");
     for(const t of body.stationboard){
       const s=t.stop,ts=Number(s.departureTimestamp);
       if(!ts||ts+Math.max(0,Number(s.delay||0)*60)<now-60||ts>now+86400||s.station?.id!==p.code)continue;
       const predicted=s.prognosis?.departure;
       const info=["计划",s.platform?"站台 "+s.platform:"",predicted?"预计 "+predicted.slice(11,16):"",Number.isFinite(s.delay)?"偏差 "+s.delay+" 分钟":""];
       out.departures.push({when:clock(ts,"Europe/Zurich"),service:[t.category,t.number,t.name].filter(Boolean).join(" "),to:t.to||"",operator:t.operator||"",detail:info.filter(Boolean).join(" · ")});
     }
     out.notes.push("transport.opendata.ch · 车站当地时间");
   }else if(kind==="beBoard"){
     if(body.stationinfo?.id!==p.code)throw Error("返回站点不一致");
     if(!Number.isFinite(Number(body.timestamp)) || Math.abs(now-Number(body.timestamp))>900)throw Error("车站公告更新时间已超过 15 分钟");
     for(const t of body.departures?.departure||[]){
       const ts=Number(t.time),del=Number(t.delay);
       if(!ts||t.left==="1"||ts+Math.max(0,del||0)<now-60||ts>now+86400)continue;
       const status=t.canceled==="1"?"已取消":del>0?"晚 "+Math.round(del/60)+" 分钟":"计划";
       out.departures.push({when:clock(ts,"Europe/Brussels"),service:t.vehicleinfo?.shortname||t.vehicle||"",to:t.station||"",operator:"",detail:[status,t.platform?"站台 "+t.platform:""].filter(Boolean).join(" · ")});
     }
     out.notes.push("iRail · 比利时当地时间");
   }else if(kind==="maBoard"||kind==="maPlan"){
     const refs=new Map((body.included||[]).map(x=>[x.type+"/"+x.id,x.attributes]));
     for(const item of body.data){
       const rel=item.relationships,a=item.attributes;
       if(rel.stop.data?.id!==p.code)continue;
       if(!a.departure_time){
         if(["CANCELLED","CANCELED","SKIPPED"].includes(a.schedule_relationship)){
           const ref=refs.get("trip/"+rel.trip.data?.id)||{};
           out.departures.push({when:"未给时刻",service:ref.name||rel.route.data?.id||"班次未标号",to:ref.headsign||"",operator:"MBTA",detail:a.schedule_relationship==="SKIPPED"?"跳站":"已取消"});
         }
         continue;
       }
       const ts=Date.parse(a.departure_time)/1000;
       if(!Number.isFinite(ts)||ts<now-60||ts>now+86400)continue;
       const tr=refs.get("trip/"+rel.trip.data?.id)||{},rt=refs.get("route/"+rel.route.data?.id)||{};
       const status=({CANCELLED:"取消",CANCELED:"取消",SKIPPED:"跳站"})[a.schedule_relationship]||(kind==="maPlan"?"计划":"预计");
       out.departures.push({when:clock(ts,"America/New_York"),service:[rt.long_name||rel.route.data?.id,tr.name].filter(Boolean).join(" "),to:tr.headsign||"",operator:"MBTA",detail:status});
     }
     if(!out.departures.length&&kind==="maBoard")out.next="maPlan";
     if(!out.next)out.notes.push("MBTA 通勤铁路 · 美国东部时间");
   }
   if(/Board$|Plan$/.test(kind)&&!out.departures.length&&!out.next)out.notes.push("未返回近期班次，不能据此判断停运。");
   out.departures.sort((a,b)=>a.when.localeCompare(b.when));
   if(out.departures.length){
     const zone=kind==="chBoard"?"Europe/Zurich":kind==="beBoard"?"Europe/Brussels":"America/New_York";
     out.notes.push("查询于 "+clock(now,zone)+"（车站当地时间）");
   }
   return out;
 }
 return {next,local,tasks,parse,calendarActive};
})();
