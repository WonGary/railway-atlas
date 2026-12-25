// Run directly with Node. No network or installed application required.
const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),crypto=require("node:crypto");
const dir=path.resolve(__dirname,"../../Web/station-directory/major/corridors");
require(path.join(dir,"engine.js"));
const catalog=require(path.join(dir,"catalog.json")),tracks=require("./tracks.json");
const times=require("./schedule.json"),ways=require("./ways.json"),stations=require("./stations.json");
const a=RailCorridors.create(catalog);
assert.equal(crypto.createHash("sha256").update(fs.readFileSync(path.join(__dirname,"tracks.json"))).digest("hex"),a.trackSHA256);
assert.deepEqual([Object.keys(a.countries).length,Object.keys(tracks).length,a.pins.length,a.entries.length,catalog.trips.length],[6,10,107,31,47]);
const service=(code,no,date)=>a.board(code).rows.find(v=>v.train===no&&v.date===date);
const x=service('ALM','001Х','2026-12-26'),b=service('TAS','001Ь','2026-12-27');
assert.deepEqual([x.when,x.end,x.minutes,x.beyond],['18:45','2026-12-27 12:58',1093,'']);
assert.deepEqual([b.when,b.end,b.minutes],['14:41','2026-12-28 09:25',1124]);
assert.deepEqual(x.calls.map(s=>s.key),['ALM','SHU','TRZ','TLK','MKT','SYM','ARS','SAR','TAS']);
assert.deepEqual(b.calls.map(s=>s.key),['TAS','SAR','SYM','MKT','TLK','TRZ','SHU','ALM']);
assert.equal(x.calls.at(-2).minutes,50);
assert.deepEqual([service('SYM','001Х','2026-12-27').when,service('SYM','001Х','2026-12-27').remaining],['06:30',388]);
assert(!service('ALM','001Х','2026-12-25'));
assert(!service('ALM','001Х','2026-12-30'));
assert(!service('TAS','001Х','2026-12-26'));
assert(!a.search('САРЫАГАШ(ГР').length);
assert.equal(service('TAS','001Х','2026-12-27').terminal,true);
assert.equal(service('ATY','329Щ','2026-12-28').terminal,true);
assert.equal(service('DUS','329Щ','2026-12-26').beyond,'伏尔加斯基');
assert.equal(service('BEY','329Щ','2026-12-28').when,'02:13');
const long=service('BIS','317Щ','2026-12-26');
assert.deepEqual([long.calls.length,long.minutes,long.end],[43,4556,'2026-12-29 22:08']);
const through=a.journey(tracks,long.id,'BIS','2026-12-26',0,42);
assert.equal(through.stops[4].arrival-through.stops[3].departure,47);
assert.equal(through.stops[25].arrival-through.stops[24].departure,77);
assert.equal(long.calls[3].departure,'2026-12-27 02:05');
assert.equal(long.calls[4].arrival,'2026-12-27 01:52');
assert.deepEqual([service('ORE','317Щ','2026-12-28').when,service('ORE','317Щ','2026-12-28').remaining],['18:04',1684]);
assert.equal(service('SSG','009Ц','2026-12-27').when,'00:06');
assert.equal(service('SSG','009Ц','2026-12-27').calls[1].arrival,'2026-12-26 23:56');
assert(a.search('阿拉木图').some(r=>r.code==='ALM'));
assert(a.search('Almaty').some(r=>r.code==='ALM'));
assert(a.search('Алматы 2').some(r=>r.code==='ALM'));
assert.equal(a.search('001X')[0].code,'ALM');
assert.equal(a.search('001Ь')[0].code,'TAS');
assert.equal(a.search('001').length,2);
assert.equal(a.identify({name:'Алматы-1',lat:43.3414464,lon:76.9491729}),"");
assert.equal(a.identify({name:'Toshkent',lat:41.2932886,lon:69.2877212,id:'node/1582352956',mode:'subway'}),"");
let direct=0,departures=0,terminals=0,sections=0,proof=0;
const checks=new Map(times.journeys.map(v=>[v.train+'-'+v.day,v]));
for(const p of a.pins){
  const hit={name:p.local,lat:p.lat,lon:p.lon,id:p.osm};
  assert.equal(a.identify(hit),p.code);
  assert(!a.identify({...hit,mode:'subway'}));
  assert(!a.identify({...hit,pid:'sample:WRONG'}));
  assert(!a.identify({...hit,lat:p.lat+1}));
  assert(a.search(p.name).some(q=>q.code===p.code));
  const board=a.board(p.code);
  if(board.rows.some(r=>!r.terminal))direct++;
  for(const row of board.rows){
    const n=row.index,end=row.calls.length-1;
    if(row.terminal){terminals++;assert.throws(()=>a.journey(tracks,row.id,p.code,row.date,n,end));continue}
    const origin=checks.get(row.id);
    assert.equal(origin.sourceStops[n][0],stations[p.code].source);
    assert.equal(origin.sourceStops[n][2],row.when);
    const full=a.journey(tracks,row.id,row.fromKey,row.day,0,end);
    const ride=a.journey(tracks,row.id,p.code,row.date,n,end);
    assert.equal(ride.stops.length,end-n+1);assert.equal(ride.legs.length,end-n);
    assert.equal(ride.stops[0].arrival,null);
    assert.equal(ride.stops.at(-1).departure,null);
    assert.equal(ride.stops.at(-1).arrival-ride.stops[0].departure,row.remaining);
    assert.equal(ride.clockLabel,row.clock);
    assert(ride.source.note.includes('上车站 '+row.clock));
    for(let j=n+1;j<=end;j++){
      const range=a.journey(tracks,row.id,p.code,row.date,n,j);
      const other=RailCorridors.sectionClock(full,n,j);
      assert.equal(other.serviceDate,row.date);
      assert.equal(other.clockLabel,row.clock);
      assert(other.source.note.includes('上车站 '+row.clock));
      assert.deepEqual(other.stops,range.stops);
      assert.equal(range.legs.length,j-n);
      assert(range.stops[0].departure>=0&&range.stops[0].departure<1440);
      assert.deepEqual(range.legs[0][0],range.stops[0].coordinate);
      assert.deepEqual(range.legs.at(-1).at(-1),range.stops.at(-1).coordinate);
      sections++;
    }
    for(const [k,day,code,time,remaining] of origin.checks){
      if(k!==p.code)continue;
      assert.equal(day,row.date);assert.equal(time,row.when);
      if(!origin.section)assert.equal(row.remaining,remaining);
      proof++;
    }
    departures++;
  }
}
assert.deepEqual([direct,departures,terminals,sections],[103,264,47,1645]);
assert.equal(proof,66); // The 67th source check is onward departure from the partial end at Atyrau.
for(const record of times.journeys){
  const trip=a.board(Object.keys(stations).find(k=>stations[k].source===record.sourceStops[0][0])).rows.find(r=>r.id===record.train+'-'+record.day);
  assert(trip);
  for(const [i,[name,at,leaves]] of record.sourceStops.entries()){
    const call=trip.calls[i];
    assert.equal(stations[call.key].source,name);
    assert.equal(call.arrival.slice(-5),at);
    if(!record.section||i!==record.sourceStops.length-1)assert.equal(call.departure.slice(-5),leaves);
  }
}
assert.throws(()=>a.journey(tracks,x.id,"ALM","2026-12-27",0,8));
assert.throws(()=>a.journey(tracks,x.id,"TAS","2026-12-26",0,8));
assert.throws(()=>a.journey(tracks,x.id,"ALM","2026-12-26",0,0));
assert.throws(()=>a.journey({},x.id,"ALM","2026-12-26",0,8));
const disconnected=structuredClone(tracks.steppe);disconnected.deltas[400]+=3000000;
assert.throws(()=>a.journey({steppe:disconnected},x.id,"ALM",x.day,0,8),/不连续/);
const mixed=structuredClone(tracks.steppe);
mixed.stops.TLK=mixed.stops.SAR;
assert.throws(()=>a.journey({steppe:mixed},x.id,"ALM",x.day,0,8),/停站/);
const invalid=structuredClone(catalog);invalid.trips.push(invalid.trips[0]);
assert.throws(()=>RailCorridors.create(invalid),/有歧义/);
const wrong=structuredClone(catalog);wrong.trips[0].calls[1][1]=2;
assert.throws(()=>RailCorridors.create(wrong),/不连续/);
const paths=Object.values(ways).flat();
console.log("PASS",a.pins.length,"station matches,",direct,"origin-capable stations,",departures,"boardings,",terminals,"terminals,",sections,"origin/destination/date selections");
console.log("PASS dated plan facts, Cyrillic suffixes, midnight dwell, railway clocks, wrong stations, duplicate dates, missing tracks and shifted segments");
console.log("Reference ways",new Set(paths.flatMap(x=>x.ways)).size,"raw track edges",paths.reduce((n,p)=>n+p.sourceEdges,0));
