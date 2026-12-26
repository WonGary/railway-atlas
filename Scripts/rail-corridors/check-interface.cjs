const {withBrowser}=require("../../Portable/check-history-network.cjs");
const path=require("node:path"),fs=require("node:fs"),assert=require("node:assert/strict");
const shots=process.env.CORRIDOR_SHOTS;
if(shots)fs.mkdirSync(shots,{recursive:true});
withBrowser(async({browser,url})=>{
 for(const [width,height,theme,font] of [[1440,900,"light",1],[1024,768,"dark",1.2],[768,1024,"light",1],[390,844,"dark",1],[340,700,"light",1.35],[320,640,"dark",1.6]]){
  try{
  const ctx=await browser.newContext({viewport:{width,height},colorScheme:theme,isMobile:width<=520,hasTouch:width<=768,locale:"zh-CN",serviceWorkers:"block"});
  const p=await ctx.newPage(),errors=[];p.on("pageerror",e=>errors.push(e.name));p.setDefaultTimeout(8500);
  await ctx.route("**/*",r=>r.request().url().startsWith(url)?r.continue():r.abort());
  await p.goto(url,{waitUntil:"domcontentloaded"});await p.waitForFunction(()=>typeof state!=="undefined"&&state.map?.getZoom()&&state.routes?.length);
  await p.evaluate(({theme,font})=>{AtlasPrefs.change("mapAppearance",theme);AtlasPrefs.change("fontScale",font)}, {theme,font});
  async function check(name,sel){
   await p.waitForTimeout(300);
   const metrics=await p.evaluate(selectors=>selectors.map(s=>{
    const e=document.querySelector(s);return [s,e.clientWidth,e.scrollWidth,e.offsetHeight];
   }),sel);
   if(shots)await p.screenshot({path:path.join(shots,name+width+".png")});
   for(const [s,c,r,h] of metrics)assert(c&&h&&r<=c+2,name+" "+s+" width="+width+" client="+c+" content="+r);
  }
  await check("home",["#mapTopbar",".top-actions"]);
  await p.locator("#quickRide").click();await p.locator(".intl-choice").first().waitFor();
  await check("list",[".workspace-content","#intlChoices",".intl-list"]);
  await p.locator(".intl-filter input").fill("317");await p.locator(".intl-choice").first().click();
  await p.locator(".intl-play").first().waitFor();
  await p.locator("#workspacePanel").waitFor({state:"hidden"});
  await check("board",[".intl-board",".departure-card","#infoContent"]);
  await p.locator(".intl-calls summary").first().click();await p.locator(".intl-call").nth(25).click();
  await p.waitForFunction(()=>document.querySelector(".intl-board .departure-meta")?.textContent.includes("Orenburg"));
  await p.locator(".intl-play").first().click();
  await p.waitForFunction(()=>state.playbackTimer!=null&&state.route?.clockLabel==="UTC+3");
  await p.waitForTimeout(330);
  assert(await p.locator("#playJourney").evaluate(e=>{const b=e.getBoundingClientRect();return e.contains(document.elementFromPoint(b.x+b.width/2,b.y+b.height/2))}),"play button occluded "+width);
  assert(await p.locator("#journeyProgress").evaluate(el=>el.clientWidth>=64),"seek target too small "+width);
  await p.locator("#playJourney").click();
  await check("player",["#playbackBar",".playback-title","#travelStats"]);
  await p.locator("#statsToggle").click();
  assert(await p.locator("#runInfo").isVisible());assert.match(await p.locator("#runInfo").innerText(),/km\/h/);
  await check("detail",["#playbackBar","#runInfo"]);
  await p.locator("#closePlayback").click();
  await p.locator("#quickStation").click();assert(!await p.locator("#intlRoutes").evaluate(v=>v.open));
  await p.locator(".line-lookup summary").click();assert(await p.locator("#globalRouteID").isVisible());
  await p.locator("#stationSearch").fill("Almaty");await p.locator('[data-world-node="sample:ALM"]').waitFor();
  await check("search",["#directoryList",".workspace-content"]);
  assert.deepEqual(errors,[]);
  console.log("PASS",width,height,theme,font,"quick journey, station change, 317Щ, details, lookup, no overflow");
  await ctx.close();
  }catch(e){console.log("FAIL",width,e.message.slice(0,120));process.exitCode=1}
 }
}).catch(e=>{console.log("FAIL",e.name,e.message.slice(0,200),e.stack?.split("\n").filter(l=>l.includes("check-interface.cjs:")).join(" ").slice(-150));process.exitCode=1});
