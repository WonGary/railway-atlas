// Compare the desktop, mobile and streamed directories before packaging.
import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";
import {createHash} from "node:crypto";
const read=path=>fs.readFileSync(new URL("../"+path,import.meta.url),"utf8");
const json=path=>JSON.parse(read(path));
const raw=read("Web/station-directory/national.js");
const context={};
vm.runInNewContext(raw,context);
vm.runInNewContext(read("Web/roam-encoding.js"),context);
const directory=structuredClone(context.atlasRailDirectory);
const feed=json("Web/data/roam/index.json");
assert.equal(feed.version,createHash("sha256").update(raw).digest("hex"));
assert.deepEqual(directory.names,feed.names);
assert.deepEqual(directory.coordinates,feed.coordinates);
const pins=new Map(json("Web/station-directory/rail-offline/pins.json").map(v=>[v[0],v]));
const fixes=json("Scripts/station-coordinates.json");
assert.deepEqual(structuredClone(context.atlasStationCorrections),fixes);
const native=new Map(json("Web/station-directory/map-points.json").map(({name,coordinate:p})=>[name,[p.latitude,p.longitude]]));
const positions=new Map(), owners=new Map();
for(const [i,name] of feed.names.entries()){
  const p=feed.coordinates[i];
  assert.ok(p?.length===2 && p.every(Number.isFinite) && Math.abs(p[0])<=90 && Math.abs(p[1])<=180 && (p[0]||p[1]),name);
  const key=p.join(","), previous=owners.get(key);
  assert.ok(!previous || previous===name,"Duplicate location: "+previous+" / "+name);
  assert.deepEqual(native.get(name),p,"Native station mismatch: "+name);
  positions.set(name,p);
  owners.set(key,name);
}
for(const [name,[old,p,id]] of Object.entries(fixes)){
  const pin=pins.get(id);
  assert.equal(pin?.[1],name);
  assert.deepEqual(pin.slice(2,4),p);
  assert.notDeepEqual(positions.get(name),old,name);
}
const base="Web/station-directory/paths/", index=json(base+"index.json");
assert.deepEqual(index.names,feed.names);
const callsByTrip=new Map();
for(const [number,calendar,calls,trip] of directory.trains) {
  assert.ok(!callsByTrip.has(trip),trip);
  for(let i=1;i<calls.length;i++) {
    assert.ok(calls[i][1]>calls[i-1][2],number+" "+trip+" invalid running time");
    if(i<calls.length-1)assert.ok(calls[i][1]<=calls[i][2],number+" "+trip+" departure before arrival");
  }
  callsByTrip.set(trip,{calendar,calls:calls.map(([id,a,b],i)=>[id,i?a:null,i+1<calls.length?b:null])});
}
const endpoints=new Map();
let count=0;
function ends(text){
  let x=0,y=0,i=0,first;
  function delta(){
    let z=0;
    for(let shift=0;shift<=30 && i<text.length;shift+=5){
      const c=text.charCodeAt(i++)-63;
      if(c<0 || c>63)break;
      z|=(c&31)<<shift;
      if(c<32)return (z>>>1)^-(z&1);
    }
    throw Error("Invalid route geometry");
  }
  while(i<text.length){
    x+=delta();y+=delta();
    if(!first)first=[y/1e5,x/1e5];
  }
  assert.ok(first);
  return [first,[y/1e5,x/1e5]];
}
function record(id,p){
  const name=index.names[id],q=positions.get(name);
  const metres=111195*Math.hypot(q[0]-p[0],(q[1]-p[1])*Math.cos(q[0]*Math.PI/180));
  if(!endpoints.has(name))endpoints.set(name,[]);
  endpoints.get(name).push(metres);
  ++count;
}
for(const file of new Set(Object.values(index.groups))){
  const bytes=read(base+file);
  assert.ok(file.endsWith("-"+createHash("sha256").update(bytes).digest("hex").slice(0,12)+".json"),file);
  const group=JSON.parse(bytes),cache=new Map();
  for(const rows of Object.values(group.trains))for(const row of rows){
    const matched=callsByTrip.get(row.id);
    assert.equal(row.c,matched?.calendar,"Calendar drift "+row.id);
    assert.deepEqual(row.s,matched.calls,"Board / route call mismatch "+row.id);
    row.p.forEach((j,i)=>{
      if(j<0)return;
      if(!cache.has(j))cache.set(j,ends(group.paths[j]));
      const [a,b]=cache.get(j);
      record(row.s[i][0],a);
      record(row.s[i+1][0],b);
    });
  }
}
// Review systematic displacement separately from individual historic track variants.
const displaced=[], individual=[];
for(const [name,offsets] of endpoints){
  const far=offsets.filter(x=>x>3000);
  if(far.length>offsets.length/2)displaced.push(name);
  if(far.length)individual.push([name,far.length,offsets.length,Math.round(Math.max(...far))]);
}
console.log(JSON.stringify({rows:feed.names.length,names:positions.size,withGeometry:endpoints.size,endpoints:count,displaced,individual}));
assert.deepEqual(displaced,[],"Station far from most known route endpoints");
assert.deepEqual(individual,[],"Review each track endpoint over 3 km from its stop");
