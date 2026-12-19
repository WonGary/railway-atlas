const assert=require("node:assert/strict"),g=require("../Web/rail-games.js");
require("../Web/station-directory/national.js");require("../Web/games/transfer-coverage.js");
const db=g.catalog(atlasRailDirectory);
let count=0;
for(const day of db.days)for(let i=0;i<3;i++){
 const m=g.dispatchMission(db,day,i);assert.ok(m,day+"/"+i);
 const choices=[];
 for(const a of m.first)for(const b of m.second){
  assert.ok(db.runs(a.row,m.origin)&&db.runs(b.row,m.origin));
  assert.equal(a.end,b.start);assert.notEqual(a.row.train,b.row.train);
  if(b.dep-a.arr>=m.wait&&(i!==1||b.arr<=m.deadline))choices.push({a,b});
 }
 const cmp=(a,b)=>i===1?b.a.dep-a.a.dep||a.b.arr-b.b.arr:a.b.arr-b.b.arr||b.a.dep-a.a.dep;
 choices.sort(cmp);
 const legal=choices.filter(r=>r.b.dep-r.a.arr>=(r.a===m.first[0]?m.delay:0)+m.wait);
 assert.ok(legal.length);
 if(i===2)assert.notEqual(cmp(choices[0],legal[0]),0);
 for(const r of m.routes)assert.equal(m.ok(r),legal.some(v=>v.a===r.a&&v.b===r.b&&cmp(v,legal[0])===0));
 count++;
 if(day==="2026-11-28")console.log(i,m.best.x,m.best.y);
}
console.log(count,"missions passed");
