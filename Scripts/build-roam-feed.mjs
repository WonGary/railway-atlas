// Generate the same national timetable as station-directory/national.js in independently verified batches.
import {readFileSync, writeFileSync, mkdirSync} from "node:fs";
import {createHash} from "node:crypto";
const input = new URL("../Web/station-directory/national.js",import.meta.url);
const output = new URL("../Web/data/roam/",import.meta.url);
const raw = readFileSync(input, "utf8");
const {trains,...directory}=JSON.parse(raw.slice(raw.indexOf("{"),raw.lastIndexOf("}")+1));
const digest = text => createHash("sha256").update(text).digest("hex");
const parts = [], count = Math.ceil(trains.length/1000);
mkdirSync(output, {recursive:true});
for (let i=0; i<count; i++) {
  const rows=trains.filter((_,index)=>index%count===i);
  const payload=JSON.stringify(rows);
  const sha256=digest(payload), file="trains-"+sha256.slice(0,16)+".json";
  writeFileSync(new URL(file,output),payload);
  parts.push({file,sha256,rows:rows.length});
}
const index={schema:1, ...directory, count:trains.length, parts, version:digest(raw)};
const encoding=digest(JSON.stringify([directory.names,directory.calendars]));
const corrections=JSON.parse(readFileSync(new URL("station-coordinates.json",import.meta.url),"utf8"));
writeFileSync(new URL("../../roam-encoding.js",output),
  'globalThis.atlasRoamEncoding = '+JSON.stringify(encoding)+';\n'+
  'globalThis.atlasStationCorrections = '+JSON.stringify(corrections)+';\n');
writeFileSync(new URL("index.json",output),JSON.stringify(index));
console.log(directory.edition, trains.length, directory.names.length, parts.length, index.version);
