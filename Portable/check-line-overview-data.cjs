const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const root=path.join(__dirname,"../Web/station-directory"), dir=path.join(root,"overviews");
require(path.join(root,"national.js"));
const catalog=globalThis.atlasRailDirectory, read=f=>JSON.parse(fs.readFileSync(path.join(dir,f)));
const decode=vm.runInNewContext(fs.readFileSync(path.join(root,"paths.js"),"utf8")+"\nRailPaths.decode",{URL,document:{baseURI:"https://test.invalid/"}});
const idx=read("index.json"), groups=new Map(), stats={lines:0,complete:0,partial:0,withTrack:0,shards:0,largestBytes:0};
const d=(a,b)=>111195*Math.hypot(a[0]-b[0],(a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));
assert.equal(idx.edition,catalog.edition);assert.equal(idx.schema,1);
for(const t of Object.values(idx.aliases)) assert.ok(Object.hasOwn(idx.files,t));
for(const [title,stops] of catalog.lines) {
  const filename=idx.files[title];assert.ok(filename,title);
  if(!groups.has(filename)) {
    groups.set(filename,read(filename));stats.shards++;
    stats.largestBytes=Math.max(stats.largestBytes,fs.statSync(path.join(dir,filename)).size);
  }
  const r=groups.get(filename)[title],names=stops.map(s=>s[0]),covered=new Set(),gaps=new Set(r.gaps),joined=new Set();
  assert.deepEqual(r.names,names);assert.equal(r.pins.length,names.length);
  for(const p of r.pins) if(p) assert.ok(p.length===2 && p.every(Number.isFinite)&&Math.abs(p[0])<=85&&Math.abs(p[1])<=180,title);
  const ends=names.map(()=>[[],[]]);
  for(const [a,b,s] of r.edges) {
    assert.ok(Number.isInteger(a)&&Number.isInteger(b)&&a>=0&&b>a&&b<names.length,title);
    const part=decode(s);assert.ok(part.length>=2,title);
    for(let i=1;i<part.length;i++) assert.ok(d(part[i-1],part[i])<=32002,`${title} ${a}→${b}`);
    for(let i=a;i<b;i++) covered.add(i);
    ends[a][1].push(part[0]);ends[b][0].push(part.at(-1));
  }
  for(const [i,shape] of r.joins) {
    const p=decode(shape);assert.ok(p.length>=2 && !joined.has(i) && !gaps.has(i),title);
    assert.ok(ends[i][0].some(a=>d(a,p[0])<=121)&&ends[i][1].some(b=>d(p.at(-1),b)<=121),`${title} ${names[i]} 接续端点`);
    joined.add(i);
  }
  for(const [i,[left,right]] of ends.entries()) {
    if (left.length && right.length && !joined.has(i)) {
      const gap=!left.some(a=>right.some(b=>d(a,b)<=120));
      assert.equal(gaps.has(i),gap,`${title} ${names[i]} 站内覆盖`);
    }
  }
  const complete=names.length>=2 && r.pins.every(Boolean) && covered.size===names.length-1 && !gaps.size;
  if(["富西线","陇海线"].includes(title)) assert.ok(complete,title);
  stats.lines++;stats[complete?"complete":"partial"]++;if(covered.size)stats.withTrack++;
}
assert.equal(stats.lines,Object.keys(idx.files).length);
console.log(JSON.stringify({...stats,edition:idx.edition,geometryDate:idx.geometryDate}));
