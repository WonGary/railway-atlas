// Compare actual formerly null slots with the catalogue, the surveyed coordinates and the served bytes.
const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),crypto=require("node:crypto");
const root=path.resolve(__dirname,".."),input=path.join(root,"Scripts/line-overview-inputs"),directory=path.join(root,"Web/station-directory");
const read=f=>JSON.parse(fs.readFileSync(f)),digest=a=>crypto.createHash("sha256").update(a).digest("hex");
const baseline=fs.readFileSync(path.join(input,"station-gaps-20261124.json")),base=JSON.parse(baseline),idx=read(path.join(directory,"overviews/index.json"));
assert.equal(digest(baseline),"2126aacbc7a11e3093a3961f4c3f5bd6af49e9b6a505a9115f937955aca6cd28");
const pools=["station-candidates.json","station-extra-candidates.json"].map(f=>read(path.join(input,f))),matches=read(path.join(input,"station-matches.json"));
const tables=pools.flatMap(p=>Object.values(p.results));
assert.equal(idx.edition,base.edition);assert.equal(idx.edition,matches.edition);for(const p of pools)assert.equal(idx.edition,p.edition);assert.equal(idx.stationLookup,1);
let missing=0,recovered=0,completeStations=0,improved=0,liveEnabled=0,heldSlots=0;
const unresolved=[],names=new Set(),oldNames=new Set();
for(const [t,line] of Object.entries(base.lines)){
  const r=read(path.join(directory,"overviews",idx.files[t]))[t],m=matches.lines[t]?.items||{};
  assert.equal(digest(r.names.join("\n")),line.order);assert.equal(r.names.length,line.count);
  if(Object.keys(m).length)improved++;
  for(const [i,name] of line.missing){
    missing++;oldNames.add(name);assert.equal(r.names[i],name);
    if(m[i]){
      const {p,ref,state}=m[i];assert.deepEqual(r.pins[i],p);assert.equal(r.stationSources[i][0],ref);
      assert.ok(tables.some(table=>table[name]?.some(hit=>hit.ref===ref&&hit.p.every((v,k)=>v===p[k]))),`${t}/${name} lacks a surveyed point`);
      assert.equal(r.stationSources[i][2],state);assert.ok(!r.lookupMissing?.includes(i));
      if(t==="昆河线"&&name==="牛街庄")assert.equal(ref,"Q17036585","do not borrow the metro station");
      recovered++;names.add(name);
    }else{
      assert.equal(r.pins[i],null);assert.ok(!r.stationSources?.[i]);
      const ask=r.lookupMissing?.includes(i) || false;
      const refs=[...new Set(tables.flatMap(s=>(s[name]||[]).map(h=>h.ref)))];
      assert.ok(ask,`${t} ${name}: live lookup disabled`);
      const held=r.lookupHeld?.[i]||[];
      assert.deepEqual([...new Set(held.map(h=>h.ref))].sort(),[...refs].sort());
      assert.ok(held.every(h=>tables.some(table=>table[name]?.some(v=>v.ref===h.ref&&v.p.every((x,k)=>x===h.p[k])))));
      if(held.length)heldSlots++;
      if(ask)liveEnabled++;
      unresolved.push({line:t,index:i,name,reason:held.length?"not-disambiguated":"no-source-match",candidateRefs:refs});
    }
  }
  if(r.pins.every(Boolean))completeStations++;
}
assert.equal(Object.keys(base.lines).length,374);assert.equal(missing,608);assert.equal(oldNames.size,352);
const summary={edition:idx.edition,examinedLines:374,originalSlots:missing,improvedLines:improved,locatedSlots:recovered,
  locatedNames:names.size,linesWithAllStationsNow:completeStations,unresolvedSlots:unresolved.length,onlineEligible:liveEnabled,held:heldSlots,withoutPriorCandidates:unresolved.length-heldSlots};
for(const [title,name,ref] of [
  ["丰沙线","西道口","node/3313545861"],["宁蓉线","亭子山","node/7197289113"],
  ["史口联络线","刘集","node/8244544091"],["川青线青黄段","棉竹南","Q133453887"],
  ["宁启线(南京)","林场","Q11105798"],["哈长联络线","崔家营子","node/9179735877"],
  ["哈长联络线","杨家粉坊","node/9179735878"],["沈大线","苏北","node/12719981062"]
]) {
  const row=read(path.join(directory,"overviews",idx.files[title]))[title],i=row.names.indexOf(name);
  assert.ok(i>=0);assert.equal(row.stationSources[i][0],ref,`${title} / ${name}`);
}
assert.equal(read(path.join(directory,"overviews",idx.files["沈大线"]))["沈大线"].stationSources[
  read(path.join(directory,"overviews",idx.files["沈大线"]))["沈大线"].names.indexOf("苏北")][2],"disused:railway");
if(process.argv.includes("--compare")) {
  const old=process.argv[process.argv.indexOf("--compare")+1],before=read(path.join(old,"index.json"));
  assert.equal(before.edition,idx.edition);let retained=0;
  for(const title of Object.keys(base.lines)) {
    const previous=read(path.join(old,before.files[title]))[title],now=read(path.join(directory,"overviews",idx.files[title]))[title];
    for(const [i,value] of Object.entries(previous.stationSources||{})) {
      assert.deepEqual(now.stationSources[i],value,`${title}/${i} changed source`);
      assert.deepEqual(now.pins[i],previous.pins[i],`${title}/${i} moved`);retained++;
    }
  }
  console.log(JSON.stringify({previousIdentitiesRetained:retained,newlyRecovered:recovered-retained}));
}
assert.equal(missing,unresolved.length+recovered);console.log(JSON.stringify(summary));
if(process.argv[2]==="--report")fs.writeFileSync(process.argv[3],JSON.stringify({summary,unresolved},null,2)+"\n");
