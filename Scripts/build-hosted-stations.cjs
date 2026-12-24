// Pages-only accelerators. Neither lookup correctness nor offline use requires them.
const fs = require("node:fs");
const path = require("node:path");
const {createHash} = require("node:crypto");
const assert = require("node:assert/strict");

function buildStationHints(directory, output) {
  const read = name => JSON.parse(fs.readFileSync(path.join(directory, name)));
  const world = read("world-stations.json"), providers = read("major/index.json");
  const buckets = Array.from({length:128}, () => []);
  // Same two normalized UTF-16 units as stationPrefixSlot in app.js.
  // A request selects a static bucket shared by many names, never a search string.
  for (const row of [...world,...providers]) {
    const slots = new Set();
    for (const token of [row[1],row[6],row[7]]) {
      if (token?.length >= 2) slots.add((31*token.charCodeAt(0)+token.charCodeAt(1))%buckets.length);
    }
    for (const slot of slots) buckets[slot].push(row);
  }
  // Keep multilingual entry points and central stations immediately usable.
  const seed = providers.filter(([name,,,,id,,aliases]) =>
    /\p{Script=Han}/u.test(aliases) || /^(jr|tokaido|us):/.test(id) ||
    /\b(hauptbahnhof|hbf|centraal|central|estação central)\b/i.test(name));
  const folder=path.join(output,"prefix");
  fs.mkdirSync(folder,{recursive:true});
  const pieces = buckets.map((rows,slot) => {
    const data = JSON.stringify(rows);
    const hash = createHash("sha256").update(data).digest("hex").slice(0,16);
    fs.writeFileSync(path.join(folder,slot+"-"+hash+".json"),data);
    return hash;
  });
  const boards=buildBoards(read,providers,output);
  const hints={seed,pieces,boards};
  assert.ok(Buffer.byteLength(JSON.stringify(hints))<65536,"station preview grew beyond its startup budget");
  return hints;
}
// A station board needs all operating dates and every calling pattern of
// its own trips, including the stops that are outside this geographic cell.
function boardSlice(source, codes) {
  const {dates,valid,version,provider,sha256}=source;
  const part={dates,valid,version,provider,sha256,shapes:{},stations:{},platforms:[],patterns:[],days:[],runs:[],index:{}};
  const ids={platforms:new Map(),patterns:new Map(),days:new Map(),runs:new Map()};
  function include(field,key,convert){
    const positions=ids[field];
    if(!positions.has(key)){
      const value=source[field][key];
      assert.notEqual(value,undefined);
      positions.set(key,part[field].push(convert(value))-1);
    }
    return positions.get(key);
  }
  function platform(row){
    part.stations[row[1]]=source.stations[row[1]];
    return row;
  }
  function run(row){
    const copy=row.slice();
    copy[1]=include("days",row[1],x=>x);
    copy[2]=include("patterns",row[2],path=>path.map(i=>include("platforms",i,platform)));
    if(row[10] && source.shapes[row[10]])part.shapes[row[10]]=source.shapes[row[10]];
    return copy;
  }
  for(const code of codes){
    part.stations[code]=source.stations[code];
    part.index[code]=source.index[code].map(i=>include("runs",i,run));
  }
  return part;
}

function buildBoards(read,providers,output){
  const boards={};
  fs.mkdirSync(path.join(output,"boards"),{recursive:true});
  for(const key of ["nl","fr"]){
    const source=read("major/"+key+".json");
    const rows=providers.filter(r=>r[4].startsWith(key+":"));
    assert.equal(rows.length,Object.keys(source.index).length);
    function divide(stations,scale){
      const groups=new Map();
      for(const row of stations){
        // Both sides use the same integer coordinates from the provider index.
        const id=[key,scale,Math.floor(row[2]*scale/1e7),Math.floor(row[3]*scale/1e7)].join("_");
        if(!groups.has(id))groups.set(id,[]);
        groups.get(id).push(row);
      }
      for(const [id,group] of groups){
        const codes=group.map(r=>r[4].slice(3));
        const trips=new Set(codes.flatMap(code=>source.index[code]));
        if(scale<16 && group.length>1 && trips.size>source.runs.length*0.12){
          divide(group,scale*2);
          continue;
        }
        const part=boardSlice(source,codes);
        const data=JSON.stringify(part);
        const hash=createHash("sha256").update(data).digest("hex").slice(0,16);
        fs.writeFileSync(path.join(output,"boards",id+"-"+hash+".json"),data);
        boards[id]=hash;
      }
    }
    divide(rows,2);
  }
  return boards;
}


module.exports = {buildStationHints};
