const fs=require("node:fs"), vm=require("node:vm"), path=require("node:path"),assert=require("node:assert/strict");
const prefix=path.resolve(__dirname,"../Web/satellite-labels");
const context=JSON.parse(fs.readFileSync(path.join(prefix,"context.json")));
let fetched=0;
const scope={atlasSatelliteContext:context,TextEncoder,TextDecoder,crypto:require("node:crypto").webcrypto,
 webkit:{messageHandlers:{atlasFrontier:{postMessage:file=>{
   fetched++;return fs.readFileSync(path.join(prefix,"frontiers",file),"utf8");
 }}}}};
vm.runInNewContext(fs.readFileSync(path.join(prefix,"styles.js"),"utf8"),scope);
(async()=>{
 const world={center:[101,37],width:1200,height:800,zoom:3};
 const style=scope.satelliteLabelStyle("openFreeMap",true,1.25,world);
 for(const provider of ["openFreeMap","versaTiles"]){
   for(const level of [0,1,2,3,4]){
     const layers=scope.satelliteLabelStyle(provider,false,1,world).layers.filter(l=>l.type==="symbol"&&(l.minzoom||0)<=level);
     assert.ok(layers.length && layers.every(l=>l.id.startsWith("atlas-country-")));
   }
 }
 await scope.loadFrontiers(world);assert.equal(fetched,0);
 const seen=new Set(),groups=new Set();
 for(const key of Object.keys(context.detailIndex)){
   const [x,y]=key.split("-").map(Number);
   const camera={center:[(x+.5)*5.625-180,(y+.5)*5.625-90],zoom:11,width:360,height:700};
   assert.ok(await scope.loadFrontiers(camera));
   assert.ok(context.coverage.split(",").includes(key));
   for(const r of context.detail){seen.add(r.path);groups.add(r.kind)}
   assert.ok(context.tileCache.size<=24);
 }
 const unique=new Set();
 for(const file of fs.readdirSync(path.join(prefix,"frontiers"))){
   if(!file.endsWith(".json"))continue;
   for(const row of Object.values(JSON.parse(fs.readFileSync(path.join(prefix,"frontiers",file)))))unique.add(row.path);
 }
 assert.equal(seen.size,unique.size);
 console.log("PASS",fetched,"regional reads;",seen.size,"unique paths,",[...groups],"; cache",context.tileCache.size);
 for(const [lon,lat,zoom] of [[117.38,49.6,11],[14.5,52.4,9],[121.14,31.28,10],[111.945,43.7,10],[-117.036,32.542,10]]){
   const c={center:[lon,lat],width:1200,height:800,zoom};
   await scope.loadFrontiers(c);
   const glyphs=scope.satelliteDetail(c,1.25).features.filter(f=>f.properties.glyph);
   assert.ok(glyphs.length>0);
   const groups=glyphs.filter(f=>f.properties.caption).map(f=>f.properties.caption.split("\n\n").map(n=>n.split(" · ")[0]).sort().join("/"));
   assert.equal(new Set(groups).size,groups.length);
   console.log(c.center,groups,"glyphs",glyphs.length,"angle range",Math.min(...glyphs.map(g=>g.properties.angle)).toFixed(1),Math.max(...glyphs.map(g=>g.properties.angle)).toFixed(1));
 }
 console.log("PASS both styles, world level 0–4, cell loading, duplicate suppression");
})().catch(e=>{console.error(e);process.exitCode=1});
