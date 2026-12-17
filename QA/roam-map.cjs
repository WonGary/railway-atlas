const {chromium}=require("playwright-core"),assert=require("node:assert/strict");
const [url,out]=process.argv.slice(2);
(async()=>{
 const b=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER});
 try{
 const p=await b.newPage({viewport:{width:1440,height:900},serviceWorkers:"block"});
 await p.route(/^https:/,r=>r.abort());
 p.setDefaultTimeout(10000);
 await p.addInitScript(()=>{
 const rows=[["G1","北京南","上海虹桥"],["G1","北京南","南京南"],["G1","北京南","德州东"],["G879","北京南","青岛"]].map(([train,from,to],i)=>({id:crypto.randomUUID(),train,from,to,date:"2026-11-2"+i,status:"travelled",note:"",source:"manual",departure:""}));
 localStorage.setItem("railway-atlas-passport",JSON.stringify(rows));
 });
 await p.goto(url+"#passport",{waitUntil:"domcontentloaded"});
 await p.waitForFunction(()=>RoamFeed.complete);
 await p.click("#footprintPanel summary");
 await p.waitForFunction(()=>!document.querySelector("#footprintOnMap").disabled);
 const legend=await p.locator("#footprintLegend").innerText();
 const stats=await p.locator("#footprintStats").innerText();
 console.log(legend,stats);assert.match(legend,/3 次/);assert.match(stats,/4 条记录/);
 assert.ok(await p.locator("#footprintMap .leaflet-overlay-pane path").count()>2);
 await p.locator("#footprintMap").screenshot({path:out+"/heat.png"});
 await p.click("#footprintOnMap");
 const colors=()=>p.evaluate(()=>{const set=new Set();state.map.eachLayer(l=>{if(l instanceof L.Polyline && l.getTooltip()?.getContent()?.textContent?.includes("次"))set.add(l.options.color)});return [...set]});
 const initial=await colors();assert.ok(initial.length>=3);console.log("map colours",initial);
 await p.uncheck("#footprintHeat");assert.equal((await colors()).length,1);
 await p.check("#footprintHeat");assert.deepEqual(await colors(),initial);
 for(const mode of ["separate","hide","together"]){await p.selectOption("#footprintFill",mode);assert.equal(await p.locator("#footprintStats").innerText(),stats);}
 console.log("map and panel update, distance invariant");
 }finally {await b.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
