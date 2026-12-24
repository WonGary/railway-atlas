// Run from the repository root with node Scripts/check-station-operations.cjs.
const assert=require("node:assert/strict");
const fs=require("node:fs"),path=require("node:path");
const folder=path.join(__dirname,"../Web/station-directory");
require(path.join(folder,"operations.js"));
const op=globalThis.RailOperations;
const read=name=>JSON.parse(fs.readFileSync(path.join(folder,name),"utf8"));
const catalog=read("operations.json"),index=read("world-stations.json");
assert.equal(new Set(index.map(r=>r[4])).size,index.length);
assert(index.some(r=>r[0]==="Berlin Hauptbahnhof (tief)"&&r[4]===2459919675));
const berlin={name:"Berlin Hauptbahnhof (tief)",id:"node/2459919675",lat:52.5246361,lon:13.3698609};
assert(op.next(berlin,"services").includes("2459919675"));
assert.equal(op.next({...berlin,id:"way/12> untrusted"},"services"),null);
const p={name:"恵那",lat:35.455222,lon:137.408518,now:Date.parse("2026-12-24T00:00:00+09:00")};
const jp=op.local(p,catalog);
assert(jp.departures.some(d=>d.service==="明知鉄道"&&d.to==="明智"&&d.when.endsWith("06:45")));
assert.equal(op.local({...p,lat:36},catalog).departures.length,0);
assert.equal(op.local({...p,now:Date.parse("2032-01-01")},catalog).departures.length,0);
const synthetic={company:"test",stops:{A:["甲",1,2],B:["乙",1,2]},
  calendar:{s:["20260101","20261231","1111111",{"20261224":"2","20270101":"1"}]},
  patterns:[["A","B","A","B"]],trips:[["s","test","1","乙",0,[90600,90660,91200,91320]]]};
const d=op.local({...p,name:"甲",lat:1,lon:2},{catalog:[],jp:[synthetic]});
assert.deepEqual(d.departures.map(d=>d.when),["2026-12-24 01:10","2026-12-24 01:20"]);
assert(!op.calendarActive(synthetic.calendar.s,"20261224",4));
assert(op.calendarActive(synthetic.calendar.s,"20270101",5));
const at={...p,code:"BE.NMBS.008813003"};
const belgium={timestamp:p.now/1000,stationinfo:{id:at.code},departures:{departure:[{time:p.now/1000+60,canceled:"1",delay:"0",vehicle:"IC",station:"B"}]}};
assert.match(op.parse(at,"beBoard",belgium).departures[0].detail,/取消/);
assert.throws(()=>op.parse({...at,now:at.now+3600000},"beBoard",belgium),/15 分钟/);
assert.throws(()=>op.parse({...at,code:"B"},"beBoard",belgium),/站点不一致/);
const sample={results:{bindings:[1,2].map(id=>({st:{value:"https://www.openstreetmap.org/node/"+id},pt:{value:"station"},n:{value:"X"},ptCoord:{value:"POINT(8 47)"}}))}};
const result=op.parse({name:"X",lat:47,lon:8},"station",sample);
assert.equal(result.candidates.length,2);assert.equal(result.next,"");
console.log("PASS",index.length,"distinct nodes, namesakes, service dates, 25:10 rollover, loop stops, cancellation, expiry and wrong-station protection");
