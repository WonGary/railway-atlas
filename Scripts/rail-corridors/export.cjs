// Export the same decoded times used by both clients. Terminal and untimed
// border records can never turn into pickup events in the exported table.
const fs=require("node:fs"),path=require("node:path"),assert=require("node:assert/strict");
const dir=path.resolve(__dirname,"../../Web/station-directory/major/corridors"),out=process.argv[2];
if(!out)throw Error("Specify a directory for the two tables");
require(dir+'/engine.js');
require(dir+'/dates.js');
const raw=CorridorDates.bundled(require(dir+'/catalog.json')),api=RailCorridors.create(raw),plans=require('./schedule.json');
const sources=require('./dated-sources.json');
const summaries=[['始发日','车次','途经国家','始发站','开车时间','本次模拟到站','到达时间','有时刻站数','全程或区间','模拟分钟','承运方（仅有据时）','哈铁站牌查询地址']];
const stops=[['车次','始发日','站序','国家','中文站名','拉丁字母站名','站牌站名','到达（铁路时钟）','发车（铁路时钟）','铁路时钟','停留分钟','可在本站上车','OSM 编号','核对方式']];
for(const trip of raw.trips){
  const first=api.board(trip.calls[0][0]).rows.find(row=>row.id===trip.id);
  const proof=plans.journeys.find(s=>s.train===trip.train&&s.day===trip.day);
  const extra=sources.checks.find(p=>p.train===trip.train&&p.date===trip.day);
  assert((proof||extra)&&first);
  summaries.push([trip.day,trip.train,first.countries,first.head,first.start,first.to,first.end,first.calls.length,
    first.beyond?"区间，站牌列至"+first.beyond:"全程",first.minutes,first.operator,first.url]);
  for(const [i,s]of first.calls.entries()){
    const last=i===first.calls.length-1,station=raw.stations[s.key];
    const verified=proof?proof.checks.some(r=>r[0]===s.key):(trip.train==="317Щ"&&["MER","TUR","ILE","ORE"].includes(s.key)&&extra.inputs.length===7);
    const reason=i===0?"始发站牌及逐站表":last?(first.beyond?"区间止点，核对后续发车":"终到站牌及逐站表"):
      verified?"逐站表及途中站牌":"逐站表";
    stops.push([trip.train,trip.day,i+1,api.countries[s.cc],s.name,s.local,station.source,
      s.arrival,s.departure,s.zone,i===0||last?"":s.minutes,s.departure?"可上车":"本例仅到达",station.osm,reason]);
  }
}
function csv(rows,name){
  const escape=v=>{
    const value=String(v);
    assert(!/^[=+@\-\t\r]/.test(value),"unexpected CSV cell");
    return '"'+value.replaceAll('"','""')+'"';
  };
  fs.writeFileSync(path.join(out,name),"\ufeff"+rows.map(r=>r.map(escape).join(',')).join('\r\n')+'\r\n');
}
assert.equal(summaries.length,98);assert.equal(stops.length,681);
fs.mkdirSync(out,{recursive:true});
csv(summaries,"班次与来源.csv");csv(stops,"逐站时刻.csv");
console.log('PASS',summaries.length-1,'runs and',stops.length-1,'dated calls');
