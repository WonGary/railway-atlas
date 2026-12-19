const { chromium } = require("playwright-core");
const assert=require("node:assert/strict");
const url=process.argv[2];
const expected=require("../Web/data/roam/index.json");
const data=require("node:fs").readFileSync(require.resolve("../Web/station-directory/national.js"),"utf8");
const full=JSON.parse(data.slice(data.indexOf("{"),data.lastIndexOf("}")+1));
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER});
 try{
 const page=await browser.newPage({serviceWorkers:"block"});
 const errors=[],requests=[];
 page.on("pageerror",e=>{console.error(e);errors.push(e.message)});
 await page.addInitScript(()=>{window.updates=[];window.addEventListener("atlas-directory",ev=>updates.push(ev.detail.data.trains.length))});
 let fault="", remote=false;
 await page.route("**/*",async route=>{
   const u=route.request().url();
   if (u==="https://atlas.test/scrambled.json") return route.fulfill({json:{...full,names:[...full.names].reverse()},headers:{"Access-Control-Allow-Origin":"*"}});
   if (u==="https://atlas.test/roam.json") {
     requests.push(u);
     return route.fulfill({json:full,headers:{"Access-Control-Allow-Origin":"*"}});
   }
   if (!u.startsWith(url)) return route.abort();
   if (u.endsWith("/national.js")) return route.fulfill({status:404,body:""});
   if (u.includes("/data/roam/")) {
     if (fault==="offline") return route.abort();
     if (fault==="corrupt" && u.includes(expected.parts[2].file)) return route.fulfill({json:[]});
     if (fault==="slow") await new Promise(r=>setTimeout(r,350));
   }
   return route.continue();
 });
 await page.goto(url,{waitUntil:"domcontentloaded"});
 const wait=async()=>page.waitForFunction(()=>RoamFeed.complete,null,{timeout:10000});
 try {await wait();} finally {console.log(await page.evaluate(()=>[RoamFeed.message,updates]));}
 const sequence=await page.evaluate(()=>updates);
 assert.ok(sequence.length>=3 && sequence[0]<expected.count && sequence.at(-1)===expected.count);
 assert.deepEqual((await page.evaluate(()=>atlasRailDirectory.trains.map(row=>row[3]))).sort(),full.trains.map(row=>row[3]).sort());
 assert.ok(await page.evaluate(()=>StationPanel.national.stations.has("南京南")));
 await page.evaluate(()=>{setWorkspaceView("route");setWorkspaceOpen(true)});
 await page.fill("#libraryDate","2026-11-24");await page.fill("#libraryTrain","G1");
 const line=page.locator("#libraryResults .directory-item").first();
 await line.waitFor();
 assert.equal(await line.innerText(),"G1 · 北京南 → 上海虹桥");
 console.log(await line.innerText());
 fault="corrupt";
 assert.equal(await page.evaluate(()=>RoamFeed.refresh()),false);
 assert.equal(await page.evaluate(()=>atlasRailDirectory.trains.length),expected.count);
 assert.match(await page.evaluate(()=>RoamFeed.message),/完整/);
 fault="slow";
 assert.equal(await page.evaluate(async()=>{const a=RoamFeed.refresh();const b=await RoamFeed.refresh("https://atlas.test/roam.json");return b&&!(await a);}),true);
 assert.deepEqual(requests,["https://atlas.test/roam.json"]);
 assert.equal(await page.evaluate(()=>RoamFeed.refresh("https://atlas.test/roam.json?secret=bad")),false);
 assert.equal(await page.evaluate(()=>RoamFeed.refresh("https://atlas.test/scrambled.json")),false);
 assert.equal(await page.evaluate(()=>atlasRailDirectory.names[0]),full.names[0]);
 fault="";
 const restored=await page.evaluate(()=>RoamFeed.refresh(new URL("data/roam/index.json",location.href).href));
 console.log(await page.evaluate(async()=>[RoamFeed.message,RoamFeed.source,await caches.keys(),(await (await caches.open("railway-atlas-roam-v1")).keys()).map(r=>r.url)]));
 assert.equal(restored,true);
 fault="offline";await page.reload({waitUntil:"domcontentloaded"});
 try{await wait()}finally{console.log(await page.evaluate(()=>[RoamFeed.message,updates]))}
 assert.equal(await page.evaluate(()=>atlasRailDirectory.trains.length),expected.count);
 assert.deepEqual(errors,[]);console.log("stream, search, corrupt chunk, switch race and offline reload passed");
 } finally {await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
