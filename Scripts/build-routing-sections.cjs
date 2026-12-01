// node Scripts/build-routing-sections.cjs
// Inputs are the published, attributed line and GTFS geometry inside this repository.
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const {createHash} = require("node:crypto");
const dir = path.resolve(__dirname, "../Web/station-directory");
const read = file => JSON.parse(fs.readFileSync(path.join(dir, file), "utf8"));
const ctx = {URL, document:{baseURI:"file:///"}};
vm.runInNewContext(fs.readFileSync(path.join(dir,"national.js"), "utf8"), ctx);
const decode = vm.runInNewContext(fs.readFileSync(path.join(dir,"paths.js"), "utf8") + ";RailPaths.decode",ctx);
const {names, coordinates, lines, edition} = ctx.atlasRailDirectory;
const pins = new Map(names.map((name,i) => [name,coordinates[i]]).filter(([,p]) => p?.[0] > 0 && p[1] > 0));
// Two OSM facilities share this name. Node 8401357513 is on the
// Beijing–Guangzhou high-speed tracks and carries railway:ref 22516.
pins.set("定州东", [38.507765,115.069055]);
const dist = (a,b) => 111195 * Math.hypot(a[0]-b[0], (a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));
const encode = points => {
  let out = "", last = [0,0];
  for (const p of points) for (const k of [1,0]) {
    const value = Math.round(p[k]*1e5), diff = value-last[k];
    let n = (diff << 1) ^ (diff >> 31);
    while (n >= 32) { out += String.fromCharCode(95+(n&31)); n >>>= 5; }
    out += String.fromCharCode(63+n);
    last[k] = value;
  }
  return out;
};
const lineMap = new Map(), atStation = new Map();
for (const [title,stops] of lines) {
  const nodes = stops.map(s => s[0]), index = new Map();
  for (const [i,name] of nodes.entries()) index.set(name,index.has(name) ? -1 : i);
  const line = {title,stops,nodes,index,sections:new Map()};
  lineMap.set(title,line);
  for (const [name,i] of index) if (i >= 0) {
    if (!atStation.has(name)) atStation.set(name,[]);
    atStation.get(name).push(line);
  }
}
function anchors(line,a,b,points,named) {
  if (a < 0 || b < 0 || a === b) return null;
  const step = Math.sign(b-a), found = [];
  for (let i=a; ; i+=step) {
    const pin = pins.get(line.nodes[i]);
    if (i === a || i === b) {
      const pos = i === a ? 0 : points.length-1;
      if (!pin || dist(points[pos],pin) > 1000) return null;
      found.push({i,pos,p:points[pos]});
    } else if (pin) {
      const cos = Math.cos(pin[0]*Math.PI/180);
      let best, error = 1000;
      for (let k=Math.floor(found.at(-1).pos); k<points.length-1; k++) {
        const p=points[k], q=points[k+1], x=(p[1]-pin[1])*cos, y=p[0]-pin[0];
        const dx=(q[1]-p[1])*cos, dy=q[0]-p[0], norm=dx*dx+dy*dy;
        const t=norm ? Math.max(0,Math.min(1,-(x*dx+y*dy)/norm)) : 0;
        const d=111195*Math.hypot(x+t*dx,y+t*dy);
        if (d<error && k+t>found.at(-1).pos && k+t<points.length-1) {
          error=d; best={i,pos:k+t,p:[p[0]+dy*t,p[1]+(q[1]-p[1])*t]};
        }
      }
      if (!best) return null;
      found.push(best);
    }
    if (i===b) break;
  }
  const pieces=[];
  for (let j=1;j<found.length;j++) {
    const x=found[j-1], y=found[j];
    if (x.pos>=y.pos) return null;
    const part=[x.p,...points.slice(Math.floor(x.pos)+1,Math.ceil(y.pos)),y.p];
    const km=part.slice(1).reduce((s,p,k)=>s+dist(part[k],p),0)/1000;
    const fare=Math.abs(line.stops[x.i][1]-line.stops[y.i][1]);
    if (!named && (!fare || Math.abs(km-fare)>Math.max(2.5,fare*.18))) return null;
    if (step<0) part.reverse();
    pieces.push({a:Math.min(x.i,y.i),b:Math.max(x.i,y.i),part});
  }
  return pieces;
}
function remember(line,pieces) {
  for (const {a,b,part} of pieces) {
    const key=`${a}/${b}`;
    if (!line.sections.has(key)) line.sections.set(key,[]);
    const choices=line.sections.get(key);
    const quality=dist(pins.get(line.nodes[a]),part[0])+dist(pins.get(line.nodes[b]),part.at(-1));
    if (choices.some(c => c.quality <= quality && dist(c.part[0],part[0])<20 && dist(c.part.at(-1),part.at(-1))<20)) continue;
    const others=choices.filter(c => dist(c.part[0],part[0])>=20 || dist(c.part.at(-1),part.at(-1))>=20);
    others.push({a,b,part,quality});
    line.sections.set(key,others.sort((l,r)=>l.quality-r.quality).slice(0,8));
  }
}
const seen=new Set();
function offer(from,to,shape,named) {
  const candidates=named ? [lineMap.get(named)] : (atStation.get(from)||[]).filter(l=>l.index.has(to));
  if (!candidates.length) return;
  const key=JSON.stringify([from,to,named,shape]);
  if (seen.has(key)) return;
  seen.add(key);
  const points=decode(shape);
  if (points.length<2 || points.some((p,i)=>i && dist(points[i-1],p)>32000)) return;
  const fits=[];
  for (const line of candidates) if (line) {
    const a=line.index.get(from)??-1,b=line.index.get(to)??-1;
    const parts=anchors(line,a,b,points,named);
    if (parts) fits.push([line,parts]);
  }
  if (fits.length===1) remember(...fits[0]);
}
const index=read("lines/index.json");
for (const file of new Set(Object.values(index))) {
  for (const [title,rows] of Object.entries(read("lines/"+file)))
    for (const [from,to,shape] of rows) offer(from,to,shape,title);
}
const paths=read("paths/index.json");
for (const file of Object.values(paths.groups).sort()) {
  const group=read("paths/"+file);
  for (const rows of Object.values(group.trains)) for (const row of rows) row.p.forEach((idx,i)=>{
    if (idx>=0 && row.k?.[i]===1)
      offer(paths.names[row.s[i][0]],paths.names[row.s[i+1][0]],group.paths[idx],null);
  });
}
const buckets=Array.from({length:32},()=>({})), files={};
for (const [title,line] of lineMap) if (line.sections.size) {
  const id=createHash("sha256").update(title).digest()[0]%buckets.length;
  const edges=Array.from(line.sections.values()).flat().sort((x,y)=>x.a-y.a || x.b-y.b || x.quality-y.quality);
  buckets[id][title]={nodes:line.nodes,edges:edges.map(({a,b,part})=>[a,b,encode(part)])};
}
const output=path.join(dir,"sections");
fs.mkdirSync(output,{recursive:true});
for (const [i,bucket] of buckets.entries()) {
  const data=JSON.stringify(bucket), hash=createHash("sha256").update(data).digest("hex").slice(0,12);
  const file=`${i}-${hash}.json`;
  fs.writeFileSync(path.join(output,file),data);
  for (const name of Object.keys(bucket)) files[name]=file;
}
fs.writeFileSync(path.join(output,"index.json"),JSON.stringify({version:1,edition,files}));
console.log(`${Object.keys(files).length} lines with reusable measured track sections`);
