// Verify that the optional Pages indexes can never change a scheduled trip.
const fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const {createHash}=require("node:crypto"),zlib=require("node:zlib");
const assert=require("node:assert/strict");
const src=path.resolve(__dirname,"../Web/station-directory");
const dst=path.resolve(process.argv[2]||src);
const read=(dir,p)=>JSON.parse(fs.readFileSync(path.join(dir,p)));
const provider=read(src,"major/index.json"),world=read(src,"world-stations.json");
const hints=vm.runInNewContext(fs.readFileSync(path.join(dst,"paths/manifest.js"),"utf-8")+";JSON.stringify(atlasStationHints)");
const {seed,pieces,boards}=JSON.parse(hints);
const known=new Map([...world,...provider].map(row=>[row[4],row]));
assert.equal(known.size,world.length+provider.length);
for(const row of seed)assert.deepEqual(row,known.get(row[4]));
for(const id of ["nl:stoparea:18188","gb:KGX","de:8011160","us:NYP","jr:1039","fr:StopArea:OCE87686006"]){
  assert(seed.some(row=>row[4]===id),id);
}
function checked(p,hash){
  const bytes=fs.readFileSync(path.join(dst,p+"-"+hash+".json"));
  assert.equal(createHash("sha256").update(bytes).digest("hex").slice(0,16),hash);
  return JSON.parse(bytes);
}
const slots=pieces.map((hash,i)=>{
  const rows=checked("prefix/"+i,hash);
  const keys=new Set(rows.map(r=>r[4]));
  assert.equal(keys.size,rows.length);
  for(const row of rows)assert.deepEqual(row,known.get(row[4]));
  return keys;
});
for(const row of known.values()){
  for(const key of [row[1],row[6],row[7]]){
    if(key?.length>=2)assert(slots[(31*key.charCodeAt(0)+key.charCodeAt(1))%pieces.length].has(row[4]),String(row[4]));
  }
}
console.log("Search index",seed.length,"starter rows,",slots.length,"groups,",known.size,"source identities");
require(path.join(src,"major/major.js"));
const when=["2026-12-24T05:40Z","2026-12-24T23:15Z","2027-03-28T01:30Z","2027-10-31T01:10Z"];
for(const key of ["fr","nl"]){
  const original=read(src,"major/"+key+".json");
  let count=0,events=0,sample=0;const seen=new Set();
  for(const [id,hash] of Object.entries(boards)){
    if(!id.startsWith(key+"_"))continue;
    const q=checked("boards/"+id,hash);
    for(const f of ["provider","version","valid","sha256","dates"])assert.deepEqual(q[f],original[f]);
    for(const [code,ids] of Object.entries(q.index)){
      count++;
      assert(!seen.has(code));seen.add(code);
      const row=known.get(key+":"+code);
      assert.deepEqual(q.stations[code],original.stations[code]);
      const k=Number(id.split("_")[1]);
      assert.equal(id,[key,k,Math.floor(row[2]*k/1e7),Math.floor(row[3]*k/1e7)].join("_"));
      assert.equal(ids.length,original.index[code].length);
      // Compare every service in the original order, including exceptions and
      // the endpoints outside this geographic cell.
      for(let i=0;i<ids.length;i++){
        events++;
        const a=original.runs[original.index[code][i]],b=q.runs[ids[i]];
        assert.equal(a[0],b[0]);assert.deepEqual(a.slice(3),b.slice(3));assert.equal(original.days[a[1]],q.days[b[1]]);
        const left=original.patterns[a[2]],right=q.patterns[b[2]];
        assert.equal(left.length,right.length);
        for(let j=0;j<left.length;j++){
          const platform=original.platforms[left[j]];
          assert.deepEqual(platform,q.platforms[right[j]]);
          assert.deepEqual(original.stations[platform[1]],q.stations[platform[1]]);
        }
      }
      if(code==="stoparea:18188"||code==="StopArea:OCE87686006"||count%370===0){
        const p={name:row[0],pid:row[4],lat:row[2]/1e7,lon:row[3]/1e7};
        for(const instant of when){
          const at=Date.parse(instant), offsets=instant===when[0]?[-1,0,1,7]:[0];
          for(const offset of offsets){
            function planned(pack){
              const context=MajorRail.planFor(p,pack,at,offset);
              assert(context);
              return MajorRail.page(null,context,pack,at,offset);
            }
            const a=planned(original),b=planned(q);
            assert.deepEqual(b,a);sample++;
            if(offset===0&&instant===when[0]&&["stoparea:18188","StopArea:OCE87686006"].includes(code)){
              const compression=x=>zlib.gzipSync(JSON.stringify(x)).length;
              console.log(id,code,b.departures.length,"gzip comparison (bytes)",compression(original),compression(q));
              if(key==="nl")assert(b.departures.some(r=>r.no==="8121"&&r.to==="Hoofddorp"));
            }
          }
        }
      }
    }
  }
  assert.equal(count,Object.keys(original.index).length);
  console.log("PASS",key,count,"station IDs,",events,"station-trip links,",sample,"date and time comparisons");
}
