// Exercise real browser fetches through the app's service worker, without network tiles.
const {withBrowser}=require("../Portable/check-history-network.cjs");
const assert=require("node:assert/strict");
withBrowser(async({browser,url})=>{
 const ctx=await browser.newContext({viewport:{width:1080,height:800}});
 const p=await ctx.newPage();
 p.setDefaultTimeout(30000);
 const requests=[];
 ctx.on("request",r=>{if(r.url().includes("/frontiers/")&&!r.serviceWorker())requests.push(r.url().split("/").pop())});
 await ctx.route(/^https:/,r=>r.abort());
 await p.goto(url,{waitUntil:"domcontentloaded"});
 await p.evaluate(async()=>{await navigator.serviceWorker.register("./sw.js");await navigator.serviceWorker.ready});
 await p.waitForFunction(()=>!!navigator.serviceWorker.controller);
 await p.addScriptTag({url:url+"satellite-labels/styles.js"});
 await p.evaluate(async()=>{
  window.atlasSatelliteContext=await (await fetch("./satellite-labels/context.json")).json();
  window.camera=(lng,lat,zoom)=>({center:[lng,lat],zoom,width:1080,height:800});
  window.region=async c=>{
    const ok=await loadFrontiers(c);
    const data=satelliteLabelStyle("openFreeMap",true,1.25,c).sources.frontier.data;
    return {ok,tiles:frontierKeys(c),labels:data.features.filter(f=>f.properties.caption).map(f=>f.properties.caption),
      count:data.features.length,coverage:atlasSatelliteContext.coverage};
  };
 });
 const world=await p.evaluate(()=>region(camera(105,35,3)));
 assert.equal(requests.length,0);assert.equal(world.count,0);
 const a=await p.evaluate(()=>region(camera(117.38,49.60,11)));
 assert.ok(a.ok&&a.labels.some(s=>s.includes("俄罗斯")&&s.includes("中国")));
 assert.equal(requests.length,a.tiles.length);assert.ok(requests.length<5);
 const fit=await p.evaluate(()=>{
   const get=lng=>satelliteDetail({center:[lng,49.6],zoom:11,width:390,height:790},1.25).features.filter(f=>f.properties.glyph);
   const left=117.25983703613281;
   const first=get(117.27700317382812),next=get(left);
   return [first.length,next.length,Math.max(...next.map(f=>Math.abs(f.geometry.coordinates[0]-left)*512*2**11/360))];
 });
 assert.ok(fit[0]>0 && fit[1]>0 && fit[2]<=180);
 console.log("PASS 390px view after 50px pan, glyph count and maximum offset",fit);
 const n=requests.length;
 const b=await p.evaluate(()=>region(camera(14.50,52.40,9)));
 assert.ok(b.ok&&b.labels.some(s=>s.includes("德国")&&s.includes("波兰")));
 assert.ok(requests.length>n);const events=requests.length;
 assert.deepEqual(await p.evaluate(()=>region(camera(117.38,49.60,11))),a);
 assert.equal(requests.length,events);
 console.log("global: 0, Manzhouli:",a.tiles,"Oder:",b.tiles,"revisit: 0 additional requests");
 const cached=await p.evaluate(async()=>{
   const found=[];
   for(const key of await caches.keys())for(const r of await (await caches.open(key)).keys())if(r.url.includes("/frontiers/"))found.push(r.url.split("/").pop());
   return found;
 });
 assert.deepEqual(cached.sort(),requests.slice().sort());
 await ctx.setOffline(true);
 await p.evaluate(()=>{const a=atlasSatelliteContext;a.tileCache.clear();a.coverage=null;a.localDetail=null});
 assert.deepEqual(await p.evaluate(()=>region(camera(117.38,49.60,11))),a);
 const fallback=await p.evaluate(()=>region(camera(124.395,40.112,12)));
 assert.ok(!fallback.ok&&fallback.labels.length===0&&fallback.count>0);
 await ctx.setOffline(false);
 const recovered=await p.evaluate(()=>region(camera(124.395,40.112,12)));
 assert.ok(recovered.ok&&recovered.labels.some(s=>s.includes("朝鲜")));
 const last=await p.evaluate(async()=>{
   const c=camera(121.14,31.28,10);
   await Promise.all([loadFrontiers(camera(-117.03,32.54,10)),loadFrontiers(camera(6.13,46.2,9)),loadFrontiers(c)]);
   return [atlasSatelliteContext.coverage,frontierKeys(c).join(","),atlasSatelliteContext.tileCache.size];
 });
 assert.equal(last[0],last[1]);assert.ok(last[2]<=24);
 console.log("offline revisit from cache, missing tile overview fallback, online retry, latest viewport wins, resident chunks",last[2]);
 await ctx.close();
}).catch(e=>{console.error(e);process.exitCode=1});
