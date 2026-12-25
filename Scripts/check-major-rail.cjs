// Offline regression. Fixtures are independent of the loaded timetable data.
const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const home=path.resolve(process.argv[2]||"Web/station-directory/major");
require(path.join(home,"major.js"));
const A=MajorRail,read=k=>JSON.parse(fs.readFileSync(path.join(home,k+".json")));
const packs={stations:read("stations"),us:fs.existsSync(path.join(home,"us.json"))?read("us"):null,nl:read("nl"),fr:read("fr")},index=read("index");
const counts={};
for(const [name,token,y,x,pid] of index){
 const p={name,pid,lat:y/1e7,lon:x/1e7},pack=packs[A.region(p)],k=pid.split(":")[0];
 if(k==="us"&&!pack){
   assert.equal(A.region(p),"us");
   const ref={BOS:[42.3515,-71.055],NYP:[40.75,-73.994],WAS:[38.897,-77.006],LAX:[34.056,-118.235],CHI:[41.879,-87.64],BAL:[39.307,-76.615],NWK:[40.734,-74.164]}[pid.slice(3)];
   assert(ref && Math.hypot(ref[0]-p.lat,ref[1]-p.lon)<.006,pid);
   counts.us=(counts.us||0)+1;
   continue;
 }
 const m=k==="tokaido"?A.extra(p,pack):A.planFor(p,pack);
 assert.equal(m?.code,pid.slice(k.length+1),pid);
 counts[k]=(counts[k]||0)+1;
}
console.log("provider identities",counts);
assert(!A.planFor({name:"London Waterloo",lat:53.2,lon:-.1},packs.stations));
assert(!A.planFor({name:"London Waterloo",lat:51.503,lon:-.112,mode:"subway"},packs.stations));
const now=Date.parse("2026-12-24T05:30:00Z");
function board(kind,code){
 const p=packs[kind],r=p.stations[code];
 const m=A.planFor({name:r[0],lat:r[1],lon:r[2],pid:kind+":"+code},p,now);
 assert.equal(m.code,code);
 return A.timetable(m,p,now,0);
}
const ny=packs.us?board("us","NYP"):[],lyon=board("fr","StopArea:OCE87723197"),ams=board("nl","stoparea:18188");
if(packs.us?.version==="20261223"&&packs.us.dates.includes("20261224")){
 assert.equal(ny.length,92);
 const t=ny.find(r=>r.no==="179"&&r.when==="2026-12-24 00:11");
 assert.equal(t.day,"20261223");assert(t.unique&&packs.us.shapes[t.shape].length>10);
 const f={providerShort:"AMTK",updatedAt:new Date(now).toISOString(),trainNum:"179",stations:[{code:"NYP",schDep:"2026-12-24T00:11-05:00",dep:"2026-12-24T00:13-05:00",status:"Departed"}]};
 A.amtrak(ny,{f:[{...f,updatedAt:"2026-12-24T04:00Z"}]},{code:"NYP"},now);assert.equal(t.status,undefined);
 A.amtrak(ny,{f:[f]},{code:"NYP"},now);assert.equal(t.status,"已发");assert.equal(t.estimate-t.planned,120000);
}
if(packs.fr.version==="2026-12-23"&&packs.fr.dates.includes("20261224"))assert(lyon.some(t=>t.no==="889461"&&t.when.endsWith("06:12")));
if(["2026-12-24","2026-12-25"].includes(packs.nl.version))assert(ams.some(t=>t.no==="8121"&&t.when.endsWith("06:35")&&t.platform==="11a"));
for(const data of [packs.fr,packs.nl,packs.us].filter(Boolean)){
 for(const run of data.runs){
  const id=run[0],ci=run[1],pi=run[2],times=run[3],arrivals=run[11],zone=run[12];
  assert.equal(data.patterns[pi].length,times.length,id);assert.equal(data.days[ci].length,data.dates.length);
  for(const n of data.patterns[pi])assert(data.stations[data.platforms[n][1]]);
  if(data.provider==="fr"||data.provider==="nl"){
   assert.equal(arrivals?.length,times.length,`${data.provider} arrivals ${id}`);
   assert.equal(zone,data.provider==="fr"?"Europe/Paris":"Europe/Amsterdam",`${data.provider} timezone ${id}`);
   let prior=-1;
   for(let i=0;i<times.length;i++)for(const minute of [arrivals[i],times[i]])if(minute>=0){
    assert(minute>=prior,`${data.provider} chronological stop time ${id} ${i}`);prior=minute;
   }
  }
 }
}
assert.equal(A.stamp(A.start("2027-03-28","Europe/Paris")+12*3600000,"Europe/Paris"),"2027-03-28 12:00");
assert.equal(A.stamp(A.start("2027-11-07","America/New_York")+12*3600000,"America/New_York"),"2027-11-07 12:00");
const germany={kind:"de",name:"Test",code:"8011160",zone:"Europe/Berlin"};
const de=A.page({departures:[{station_eva:"8011160",type:"ICE",train_no:"77",sched_departure:now/1000,departure_is_cancelled:1,departure_delay:0,departure_has_realtime:true}]},germany,{},now);
assert.equal(de.departures[0].status,"已取消");
assert(!A.page({departures:[{station_eva:"8011160",type:"ICE",train_no:"78",sched_departure:now/1000,departure_delay:0}]},germany,{},now).departures[0].detail.includes("按时"));
assert(!A.page({departures:[{station_eva:"8000105",type:"ICE",train_no:"77",sched_departure:now/1000}]},germany,{},now).departures.length);
const gb={kind:"gb",name:"London",slug:"london-kings-cross",code:"KGX",zone:"Europe/London"};
const sample={departureStation:{crs:"KGX"},generatedAt:new Date(now).toISOString(),services:[{serviceType:{mode:"Train"},destination:[{locationName:"York"}],trainUid:"ABC",departureInfo:{scheduled:new Date(now).toISOString()},status:{status:"Cancelled"},operator:{name:"LNER"}}]};
const html=()=>'<script id="__NEXT_DATA__">'+JSON.stringify({props:{pageProps:{liveTrainsState:{queries:[{state:{data:{pages:[sample]}}}]}}}})+'</script>';
assert.equal(A.page(html(),gb,{},now).departures[0].status,"已取消");
sample.departureStation.crs="YRK";assert.equal(A.page(html(),gb,{},now).departures.length,0);
const jp=A.extra({name:"東京",lat:35.681,lon:139.767},packs.stations);
assert.equal(jp.urls.length,1);assert(jp.urls[0].endsWith("departure_info_1_2.json"));
const jpraw={departureInfo:{datetime:now/1000,data:[{train:"6",trainNumber:"1",departureTime:360,terminalStation:"30",departureFlag:true,stations:["2","3"]}]}};
assert.equal(A.central(jp,jpraw,packs.stations,now).departures[0].status,"已发");
assert.equal(A.central(jp,jpraw,packs.stations,now+3600000).departures.length,0);
// Minimal GTFS-RT messages to test refusal of stale, ambiguous and wrong-day joins.
function num(n){const r=[];do{let c=n%128;n=Math.floor(n/128);r.push(n?c+128:c)}while(n);return r}
const str=s=>Array.from(Buffer.from(s));
const field=(k,v)=>Array.isArray(v)?[...num(k*8+2),...num(v.length),...v]:[...num(k*8),...num(v)];
function feed(day,kind,rel=0,time=now/1000){
 const header=[...field(1,str("2.0")),...field(3,time)];
 const trip=[...field(1,str("123")),...field(3,str(day)),...field(4,kind)];
 const update=[...field(1,trip),...field(2,[...field(4,str("A")),...field(5,rel),...field(3,field(1,600))])];
 return Uint8Array.from([...field(1,header),...field(2,field(3,update))]);
}
const t={id:"123",day:"20261224",unique:true,stop:"A",planned:now};
A.realtime([t],feed("20261223",3),now);assert(!t.status);
assert.throws(()=>A.realtime([t],feed("20261224",0,0,now/1000-1800),now));
A.realtime([t],feed("20261224",0),now);assert.equal(t.estimate-now,600000);
A.realtime([t],feed("20261224",0,1),now);assert.equal(t.status,"跳站");assert(!t.estimate);
A.realtime([t],feed("20261224",3),now);assert.equal(t.status,"已取消");
console.log("PASS timetable references, epoch, operating day, DST, wrong station, cancellation, skipped stop, expiry and train shape");
