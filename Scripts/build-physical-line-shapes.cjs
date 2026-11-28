// Run after build-line-sections.cjs. Cut a verified through train's shape at
// measured positions on that shape; unlocated junctions remain in the station list.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const {createHash} = require("node:crypto");
const dir = path.resolve(__dirname, "../Web/station-directory");
const read = file => JSON.parse(fs.readFileSync(path.join(dir,file),"utf8"));
const ctx = {URL,document:{baseURI:"file:///"}};
vm.runInNewContext(fs.readFileSync(path.join(dir,"national.js"),"utf8"), ctx);
vm.runInNewContext(fs.readFileSync(path.join(dir,"paths.js"),"utf8") + ";this.decode=RailPaths.decode;",ctx);
const catalog = ctx.atlasRailDirectory, timetable = read("paths/index.json");
const stationPositions = new Map(catalog.names.map((name,i)=>[name,catalog.coordinates[i]]));
const distance = (a,b) => 111195 * Math.hypot(a[0]-b[0],(a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));

function project(pin,points) {
  let best = {distance:Infinity};
  const scale = Math.cos(pin[0]*Math.PI/180);
  for (let i=0;i+1<points.length;i++) {
    const a=points[i], b=points[i+1], dx=(b[1]-a[1])*scale, dy=b[0]-a[0];
    const norm=dx*dx+dy*dy;
    if (!norm) continue;
    const t=Math.max(0,Math.min(1,((pin[1]-a[1])*scale*dx+(pin[0]-a[0])*dy)/norm));
    const point=[a[0]+t*dy,a[1]+t*(b[1]-a[1])], error=distance(pin,point);
    if (error<best.distance) best={point,vertex:i+t,distance:error};
  }
  assert.ok(best.distance<=1400,"station does not lie on this train shape");
  return best;
}

function encode(points) {
  const previous=[0,0];
  let text="";
  for(const p of points) for (const axis of [1,0]) {
    const next=Math.round(p[axis]*1e5), delta=next-previous[axis];
    let n=(delta<<1)^(delta>>31);
    while(n>=32) { text+=String.fromCharCode(95+(n&31)); n>>>=5; }
    text+=String.fromCharCode(63+n);
    previous[axis]=next;
  }
  return text;
}
const index=read("lines/index.json");
for (const {title,train} of Object.values(read("lines/physical-lines.json"))) {
  const [,stops]=catalog.lines.find(([name])=>name===title);
  const day=catalog.edition.replaceAll("-","");
  const candidates=timetable.lookup[train].flatMap(key=>{
    const group=read("paths/"+timetable.groups[key]);
    return (group.trains[train]||[]).filter(row=>timetable.calendars[row.c].includes(day)).map(row=>({row,group}));
  });
  assert.equal(candidates.length,1,`${train} needs a unique active service on ${day}`);
  const {row,group}=candidates[0], calls=row.s.map(([code])=>timetable.names[code]);
  const start=calls.indexOf(stops[0][0]), end=calls.indexOf(stops.at(-1)[0]);
  assert.ok(start>=0 && end>start);
  const positions=calls.slice(start,end+1).map(n=>stops.findIndex(s=>s[0]===n));
  assert.ok(positions.every((p,i)=>p>=0 && (!i || p>positions[i-1])),"train calls disagree with line order");
  const points=[];
  for(let i=start;i<end;i++) {
    assert.ok(row.p[i]>=0 && row.k[i]===1,"missing published train shape");
    const leg=ctx.decode(group.paths[row.p[i]]);
    assert.ok(leg.length>1 && (!points.length || distance(points.at(-1),leg[0])<2),"disconnected train shape");
    points.push(...(points.length?leg.slice(1):leg));
  }
  assert.ok(points.slice(1).every((p,i)=>distance(points[i],p)<16000));
  const anchors=stops.filter(([name])=>stationPositions.get(name)?.[0]).map(([name,km])=>({
    name,km,...project(stationPositions.get(name),points)
  }));
  const sections=anchors.slice(1).map((b,i)=>{
    const a=anchors[i];
    assert.ok(b.vertex>a.vertex);
    const part=[a.point,...points.slice(Math.floor(a.vertex)+1,Math.ceil(b.vertex)),b.point];
    const length=part.slice(1).reduce((sum,p,j)=>sum+distance(part[j],p)/1000,0);
    assert.ok(Math.abs(length-(b.km-a.km))<=Math.max(2.5,(b.km-a.km)*0.08),`${a.name} → ${b.name}: ${length} km`);
    return [a.name,b.name,encode(part)];
  });
  const data=JSON.stringify({[title]:sections});
  const file="physical-"+createHash("sha256").update(data).digest("hex").slice(0,12)+".json";
  fs.writeFileSync(path.join(dir,"lines",file),data);
  index[title]=file;
  console.log(`${title} ${train} ${day} · ${anchors.length}/${stops.length} surveyed stations · ${sections.length} joined paths`);
}
fs.writeFileSync(path.join(dir,"lines/index.json"),JSON.stringify(index));
