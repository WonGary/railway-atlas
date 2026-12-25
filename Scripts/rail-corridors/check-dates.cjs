const fs=require("node:fs"),path=require("node:path"),assert=require("node:assert/strict"),crypto=require("node:crypto");
const folder=path.resolve(__dirname,"../../Web/station-directory/major/corridors");
require(folder+"/engine.js");require(folder+"/dates.js");
const seed=require(folder+"/catalog.json"),extra=require(folder+"/plans.json"),proof=require("./dated-sources.json");
const api=RailCorridors.create(CorridorDates.merge(seed,extra));
assert.deepEqual(CorridorDates.bundled(seed).trips,CorridorDates.merge(seed,extra).trips);
const station=(k,no,date)=>api.board(k).rows.find(r=>r.train===no&&r.date===date);
const shapes={};
for(const [line,spec] of Object.entries(seed.trackFiles)){
  const bytes=fs.readFileSync(folder+"/tracks/"+line+"-"+spec.sha256.slice(0,16)+".json");
  assert.equal(bytes.length,spec.bytes);
  assert.equal(crypto.createHash("sha256").update(bytes).digest("hex"),spec.sha256);
  const data=JSON.parse(bytes);assert.deepEqual(Object.keys(data),[line]);
  Object.assign(shapes,data);
}
assert.deepEqual(shapes,require("./tracks.json"));
assert.equal(new Set(extra.map(r=>r.train)).size,18);
assert.equal(Object.keys(proof.inputs).length,106);
const online=new Set(),proofById=new Map(proof.checks.map(p=>[p.train+"-"+p.date,p.inputs]));
let sections=0,services=0,boardings=0;
for(const p of api.pins)for(const r of api.board(p.code).rows){
  if(r.terminal)continue;
  boardings++;
  const file=proofById.get(r.id);
  if(r.index===0){
    services++;
    if(file){
      assert.equal(file.length,r.train==="317Щ"?7:3);
      assert.equal(proof.inputs[file[0]].day,r.day);
      assert.equal(proof.inputs[file[1]].train,r.train);
      assert.equal(proof.inputs[file[1]].time,r.when+":00");
      assert.equal(proof.inputs[file[2]].station,seed.ends[r.train][0]);
      for(const k of file){assert.match(proof.inputs[k].sha256,/^[a-f0-9]{64}$/);online.add(k)}
    }
  }
  if(file){
    const v=extra.find(t=>r.train===t.train&&r.day===t.day);
    assert.equal(CorridorDates.departureDay(seed,r.train,p.code,r.date),r.day);
    assert.equal(CorridorDates.accept(seed,v,r.train,p.code,r.date).id,r.id);
  }
  for(let j=r.index+1;j<r.calls.length;j++){
    const trip=api.journey({[r.line]:shapes[r.line]},r.id,p.code,r.date,r.index,j);
    assert.equal(trip.stops[0].stationKey,p.code);
    assert.equal(trip.stops.at(-1).stationKey,r.calls[j].key);
    assert.equal(trip.legs.length,j-r.index);assert.equal(trip.source.retrievedOn,r.checked);
    assert.equal(trip.referenceSimulation,true);
    assert.equal(trip.serviceDate,r.date);
    const calc=(s,o)=>Date.parse(s.replace(" ","T")+":00Z")/60000-o;
    const elapsed=calc(r.calls[j].arrival,seed.stations[r.calls[j].key].offset)-calc(r.calls[r.index].departure,seed.stations[p.code].offset);
    assert.equal(trip.stops.at(-1).arrival-trip.stops[0].departure,elapsed);
    sections++;
  }
}
assert.deepEqual([services,boardings,sections,online.size],[97,583,4239,106]);
const x=station("ALM","001Х","2026-12-31"),m=station("SYM","001Х","2027-01-01"),b=station("TAS","001Ь","2027-01-01");
assert.deepEqual([x.start,x.end,x.calls.length,m.when,m.id,m.remaining],["2026-12-31 18:45","2027-01-01 12:58",9,"06:30",x.id,388]);
assert.equal(b.calls.length,8);assert(!b.calls.some(c=>c.key==="ARS"));
assert.equal(CorridorDates.departureDay(seed,"009Ц","SSG","2027-01-01"),"2026-12-31");
assert.equal(station("SSG","009Ц","2027-01-01").calls[1].arrival,"2026-12-31 23:56");
assert.equal(station("SSG","009Ц","2027-01-01").when,"00:06");
assert.equal(station("ATY","329Щ","2027-01-04").when,"10:00");
assert.equal(station("ATY","329Щ","2027-01-04").terminal,true);
assert.equal(station("DUS","329Щ","2027-01-02").beyond,"伏尔加斯基");
const long=station("BIS","317Щ","2027-01-02");
assert.deepEqual([long.end,long.calls.length,long.minutes],["2027-01-05 22:08",43,4556]);
const full=api.journey(shapes,long.id,"BIS",long.day,0,42);
assert.deepEqual([full.stops[4].arrival-full.stops[3].departure,full.stops[25].arrival-full.stops[24].departure],[47,77]);
const v=extra.find(t=>t.train==="001Х"&&t.day==="2026-12-31");
assert.throws(()=>CorridorDates.accept(seed,v,"001Х","SYM","2026-12-31"));
assert.throws(()=>CorridorDates.accept(seed,v,"001Ь","SYM","2027-01-01"));
assert.throws(()=>CorridorDates.accept(seed,v,"001Х","TAS","2027-01-01"));
assert.throws(()=>CorridorDates.merge(seed,[v,v]));
assert.throws(()=>CorridorDates.verify(seed,{...v,day:"2026-02-29"}));
assert.throws(()=>CorridorDates.verify(seed,{...v,endDay:"2027-01-02"}));
assert.throws(()=>CorridorDates.verify(seed,{...v,track:seed.trackFiles.neva.sha256}));
assert.throws(()=>CorridorDates.verify(seed,{...v,terminal:"2700000"}));
assert.throws(()=>CorridorDates.verify(seed,{...v,calls:v.calls.slice(1)}));
assert.throws(()=>CorridorDates.verify(seed,{...extra.find(r=>r.train==="317Щ"),zones:[]}));
assert.throws(()=>CorridorDates.verify(seed,{...extra.find(r=>r.train==="329Щ"),remaining:0}));
const testStore=()=>CorridorDates.nativeStore(JSON.stringify({...seed,supplement:undefined}),"[]"),one=testStore(),two=testStore();
one.restore("[]");assert(!one.api.board("SYM").dates.includes("2027-01-01"));
const text=one.add(JSON.stringify(v),"001Х","SYM","2027-01-01");two.restore(text);
assert.equal(two.api.journey(shapes,x.id,"SYM","2027-01-01",5,8).legs.length,3);
assert.throws(()=>one.add(JSON.stringify({...v,track:"bad"}),"001Х","SYM","2027-01-01"));
assert(one.api.board("SYM").dates.includes("2027-01-01"));
two.restore("not valid");assert(two.api.board("ALM").dates.includes("2026-12-26"));
assert.equal(CorridorDates.usable(seed,[null,{foo:3},v,{...v,track:"bad"}]).length,1);
console.log("PASS",services,"dated services,",boardings,"boardings,",sections,"dated station pairs, 10 split tracks,",online.size,"source tables");
console.log("PASS New Year, 2 clock changes, cross-midnight dwell, partial journey, duplicate and wrong dates, offline reopening");

const fresh={...v,checked:"2026-12-28"},stale={...v,checked:"2026-12-27"};
assert.throws(()=>CorridorDates.upsert(seed,[fresh],stale),/已有更新/);
assert.throws(()=>CorridorDates.upsert(CorridorDates.merge(seed,[fresh]),[],stale),/已有更新/);
const conflicting=structuredClone(fresh);conflicting.calls[2][1]+=1;
assert.throws(()=>CorridorDates.upsert(seed,[fresh],conflicting),/不一致/);
assert.deepEqual(CorridorDates.upsert(seed,[fresh],conflicting,true),[conflicting]);
const twoDates=CorridorDates.usable(seed,[fresh,stale]);assert.deepEqual(twoDates,[fresh]);
console.log("PASS older date files cannot displace newer local schedules, same-day conflicts require a direct check");
