// Line dates and individual way dates are two distinct datasets. Do not transfer dates across them.
import {readFileSync,writeFileSync,existsSync,renameSync} from "node:fs";
import {execFileSync} from "node:child_process";
import {join} from "node:path";
import {createHash} from "node:crypto";
import history from "../Web/history-network.js";
const web=new URL("../Web/",import.meta.url);
const read=name=>JSON.parse(readFileSync(new URL(name,web)));
const output=(name,value)=>writeFileSync(new URL("games/"+name+".json",web),JSON.stringify(value));
const data=read("data/china-metro-overview.json");
const routes=[];
for(const {city,route} of data.records) {
  const day=route.tags.opening_date || route.tags.start_date;
  if(!history.civilDate(day) || !/^relation\/\d+$/.test(route.id))continue;
  routes.push({city,id:route.id,name:route.name,day});
}
routes.sort((a,b)=>a.day.localeCompare(b.day));
const cities=read("data/metro-index.json").cities.map(({id,name,bounds})=>({id,name,bounds}));
const shenzhen=cities.find(c=>c.id==="shenzhen");
shenzhen.bounds=[22.515,113.83,22.705,114.24];
shenzhen.name="深圳城区";
const catalog={sourceDate:data.sourceDate,credit:"© OpenStreetMap contributors · ODbL 1.0",routes,cities};
const cache=process.argv[2], source="https://ovp.dresel.systems/api-as/interpreter";
const hash=buf=>createHash("sha256").update(buf).digest("hex");
for(const id of process.argv.slice(3)) {
  const city=cities.find(c=>c.id===id);
  if(!city) throw Error("missing city "+id);
  const query='[out:json][timeout:22];way["railway"~"^(subway|light_rail|tram|monorail|rail)$"][~"^(opening_date|start_date)$"~"."]('+city.bounds.join(",")+');out tags geom 2500;';
  const name=join(cache,id+"-"+hash(query).slice(0,10)+".json");
  try {
    let file=name;
    try {JSON.parse(readFileSync(name));} catch {
      file=name+".part";
      execFileSync("curl",["-fsSL","--compressed","--max-time","120","--max-filesize","16000000","--get",source,"--data-urlencode","data="+query,"--output",file]);
    }
    const buf=readFileSync(file),doc=JSON.parse(buf);
    if(!doc.osm3s?.timestamp_osm_base||doc.remark||!Array.isArray(doc.elements))throw Error("incomplete response");
    if (file!==name)renameSync(file,name);
    const ways=[];
    for (const {id,type,tags,geometry} of doc.elements){
      if(type!=="way"||!tags||["siding","yard","spur"].includes(tags.service)||!(geometry?.length>1))continue;
      const opened=[tags.opening_date,tags.start_date].find(day=>history.civilDate(day));
      if(!opened || geometry.some(p=>Math.abs(p.lat)>85 || Math.abs(p.lon)>180))continue;
      ways.push({way:id,name:tags["name:zh-Hans"]||tags["name:zh"]||tags.name||"铁路区段",opened,
        started:history.civilDate(tags["construction:start_date"])?tags["construction:start_date"]:undefined,
        closed:[tags.end_date,tags.closure_date].find(day=>history.civilDate(day)),
        points:geometry.map(p=>[p.lat,p.lon])});
    }
    if(ways.length) {
      city.file="ways-"+id+".json";
      const pack={id:city.id,title:city.name,source,query,sha256:hash(buf),timestamp:doc.osm3s.timestamp_osm_base,credit:catalog.credit,ways};
      output("ways-"+id,pack);
      console.log(id,ways.length,pack.timestamp);
    } else console.warn(id,"no dated ways");
  }catch(e){console.warn(id,e.message.slice(0,160));}
}
for (const city of cities) {
  const file="ways-"+city.id+".json";
  if (existsSync(new URL("games/"+file,web))) city.file=file;
}
output("chronology",catalog);
console.log(routes.length,"relation dates",cities.length,"cities");
