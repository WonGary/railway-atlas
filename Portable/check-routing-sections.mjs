import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {readFileSync} from "node:fs";
import vm from "node:vm";

const root = new URL("../Web/",import.meta.url);
const read = name => readFileSync(new URL(name,root),"utf8");
const context = vm.createContext({URL,document:{baseURI:root.href}});
vm.runInContext(read("library.js"), context);
vm.runInContext(read("station-directory/national.js"), context);
const manifest = process.argv[2] ? readFileSync(process.argv[2], "utf8") : read("station-directory/paths/manifest.js");
vm.runInContext(manifest, context);
for (const file of ["section-router.js", "paths.js"])
  vm.runInContext(read("station-directory/" + file), context);
const {atlasRailDirectory:directory} = context;
const router = vm.runInContext("RailSectionRouter",context);
const paths = vm.runInContext("RailPaths",context);
const index = JSON.parse(read("station-directory/sections/index.json"));
const groups = {};
for (const file of new Set(Object.values(index.files))) {
  const text = read("station-directory/sections/"+file);
  assert.ok(file.endsWith(createHash("sha256").update(text).digest("hex").slice(0,12)+".json"));
  groups[file] = JSON.parse(text);
}

// Reconstruct the dated D996 itinerary from the distributed public line directory.
const stations = ["成都东","广元","汉中","西安北","石家庄","高碑店东","北京丰台"];
const nodes = [{station:stations[0],kilometre:0}], edges = [];
for (const [source,title,destination] of [
  ["西成客专线","西成客专线","西安北"],["徐兰高速线","徐兰高速线","郑州东"],["京广高速线","京广高铁","北京丰台"]
]) {
  const rows = directory.lines.find(([name])=>name===source)[1];
  const start = rows.findIndex(([name])=>name===nodes.at(-1).station);
  const end = rows.findIndex(([name])=>name===destination);
  assert.ok(start>=0 && end>=0 && start!==end);
  const step = Math.sign(end-start);
  for (let i=start; i!==end; i+=step) {
    const [station,km] = rows[i+step];
    nodes.push({station,kilometre:nodes.at(-1).kilometre+Math.abs(km-rows[i][1])});
    edges.push({lineName:title});
  }
}
const stopIndices = stations.map(name=>nodes.findIndex(node=>node.station===name));
const plan = {nodes,edges,stopIndices};
assert.deepEqual(stopIndices.map(i=>nodes[i].kilometre),[0,278,416,658,1593,1791,1867]);
const files = router.lineFiles(plan,index.files);
const complete = (available=files,seeds=[]) => router.complete(plan,stations,available,groups,paths.decode,seeds);
const legs = complete();
assert.equal(legs.length,6);
assert.ok(legs.every(leg=>leg.length>2));
assert.equal(paths.gapsFor(stations.map(name=>({name})),legs).length,0);
const zhengzhou = directory.coordinates[directory.names.indexOf("郑州东")];
assert.ok(legs[3].some(p=>Math.hypot(p[0]-zhengzhou[0],p[1]-zhengzhou[1])<0.008));
const seeds = [[],legs[1],[],[],[],[]];
assert.equal(complete(files,seeds)[1],seeds[1]);
const partial = complete(Object.fromEntries(Object.entries(files).filter(([name])=>name!=="徐兰高速线")));
assert.deepEqual(Array.from(partial,p=>p.length>1),[true,true,true,false,true,true]);
assert.equal(paths.sectionPlan(plan,4,6).nodes.at(-1).kilometre,274);
if (context.atlasHostedRouting) {
  const requests = [];
  context.fetch = async url => {
    requests.push(String(url));
    throw Error("Network disabled for the hosted routing check");
  };
  const times = [[null,1168], [1252,1256], [1299,1301], [1376,1389], [1758,1760], [1815,1817], [1847,null]];
  const stops = stations.map((station, i) => ({station, arrival: times[i][0], departure: times[i][1]}));
  const route = await paths.find({train: "D996", date: "2026-11-26", stops, routing: plan});
  assert.deepEqual(requests, []);
  assert.equal(route.geometryAvailable, true);
  assert.deepEqual(route.legs, legs);
}
console.log("D996: 6 continuous intervals via 郑州东; boarding slice, retained geometry and missing-line recovery passed.");
