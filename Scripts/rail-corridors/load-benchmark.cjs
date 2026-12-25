// Matched transfer experiment. Same source points, same engine, same route,
// interleaved order; rate limit applies only to the two geometry requests.
const fs=require("node:fs"),path=require("node:path"),assert=require("node:assert/strict");
const {withBrowser}=require("../../Portable/check-history-network.cjs");
const root=path.resolve(__dirname,"../../Web/station-directory/major/corridors"),seed=require(root+"/catalog.json");
const all=fs.readFileSync(path.resolve(__dirname,"tracks.json")),spec=seed.trackFiles.steppe;
const part=fs.readFileSync(path.join(root,"tracks","steppe-"+spec.sha256.slice(0,16)+".json"));
const mock={"/whole.json":{body:all,contentType:"application/json"},"/steppe.json":{body:part,contentType:"application/json"},
  "/measurement.html":{body:'<!doctype html><meta charset="utf-8"><script src="/station-directory/major/corridors/engine.js"></script>',contentType:"text/html"}};
withBrowser(async({browser,url})=>{
  const page=await browser.newPage({serviceWorkers:"block"});await page.goto(url+"measurement.html");
  const session=await page.context().newCDPSession(page);
  await session.send("Network.enable");await session.send("Network.setCacheDisabled",{cacheDisabled:true});
  const settings={offline:false,latency:60,downloadThroughput:1000000,uploadThroughput:500000};
  await session.send("Network.emulateNetworkConditions",settings);
  const results={old:[],split:[]};
  for(let i=0;i<6;i++)for(const kind of (i%2===0?["old","split"]:["split","old"])){
    const one=await page.evaluate(async({seed,kind})=>{
      const a=RailCorridors.create(seed);
      const before=performance.now(),r=await fetch(kind==="old"?"/whole.json":"/steppe.json",{cache:"no-store"});
      const bytes=await r.arrayBuffer(),ready=performance.now();
      const sha=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",bytes)),n=>n.toString(16).padStart(2,"0")).join("");
      if(sha!==(kind==="old"?seed.trackSHA256:seed.trackFiles.steppe.sha256))throw Error("hash changed");
      const route=a.journey(JSON.parse(new TextDecoder().decode(bytes)),"001Х-2026-12-26","ALM","2026-12-26",0,8);
      return {time:Math.round(performance.now()-before),network:Math.round(ready-before),bytes:bytes.byteLength,
        legs:route.legs.length,points:route.legs.reduce((n,r)=>n+r.length,0),arrival:route.stops.at(-1).arrival};
    },{seed,kind});
    assert.equal(one.legs,8);assert.equal(one.arrival,2218);
    assert.equal(one.bytes,kind==="old"?652691:92124);
    assert.equal(one.points,8123);results[kind].push(one);
  }
  function median(a){const v=a.map(r=>r.time).sort((a,b)=>a-b);return (v[2]+v[3])/2}
  const stats={settings,samplesPerVersion:6,cached:false,route:"001Х-2026-12-26 ALM-TAS",unit:"ms",
    scope:"geometry request through checksum, JSON parse and same route generation; no station list, base tiles or player UI",
    oldMedian:median(results.old),splitMedian:median(results.split),results};
  assert(stats.oldMedian>stats.splitMedian);
  console.log("PASS six interleaved cold pairs",stats.oldMedian,stats.splitMedian,"ms");
  if(process.argv[2])fs.writeFileSync(process.argv[2],JSON.stringify(stats,null,2));
  await page.close();
},mock).catch(e=>{console.error("FAIL",e.name,e.message.slice(0,169));process.exitCode=1});
