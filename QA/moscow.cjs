const {chromium}=require("playwright-core"),assert=require("node:assert/strict");
(async()=>{
const b=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER});
try{
const p=await b.newPage({viewport:{width:1050,height:800},serviceWorkers:"block"});
await p.route(/^https:/,r=>r.abort());
await p.goto(process.argv[2],{waitUntil:"domcontentloaded"});
await p.waitForFunction(()=>RoamFeed.complete);
console.log(await p.evaluate(async()=>{
const city=state.metroCities.find(c=>c.name==="莫斯科");
const data=await (await fetch("data/city-packs/6bac443139039bae1e519a2078050a17844718bae24c8f2f72a24ea3fced58f9.json")).json();
setWorkspaceOpen(false);state.showMetro=true;
state.map.setView([55.75,37.61],10,{animate:false});
const layers=buildMetroCityLayers(city,data);state.metroCityLayers.set(city.id,layers);refreshMetroDetailVisibility();
return [layers.routeLines.length,layers.stationMarkers.size,layers.routeLines.filter(l=>l.construction).length];
}));
await p.waitForTimeout(1200);
console.log("labels",await p.locator(".station-label").count());
await p.locator("#map").screenshot({path:process.argv[3]+"/moscow.png"});
}finally{await b.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
