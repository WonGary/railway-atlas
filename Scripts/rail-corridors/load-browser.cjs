// Isolated real UI. The only external network used with --live is the
// launcher's fixed public timetable transport on 127.0.0.1.
const fs=require("node:fs"),path=require("node:path"),assert=require("node:assert/strict");
const {withBrowser}=require("../../Portable/check-history-network.cjs");
const screen=process.env.CORRIDOR_SHOTS,live=process.argv.includes("--live"),legacy=process.argv.includes("--legacy");
const root=path.resolve(__dirname,"../../Web/station-directory/major/corridors");
const catalog=require(root+"/catalog.json");
const relative="station-directory/major/corridors/";
const samples=[],errors=[];
withBrowser(async({browser,url})=>{
  const ctx=await browser.newContext({viewport:{width:390,height:844},locale:"zh-CN",isMobile:true,hasTouch:true,
    timezoneId:"Pacific/Honolulu",serviceWorkers:(live||legacy)?"block":"allow"});
  const p=await ctx.newPage(),track=[],bridge=[],requests=[];
  p.setDefaultTimeout(16000);
  p.on("pageerror",e=>errors.push(e.name+": "+e.message.slice(0,135)));
  ctx.on("request",r=>{
    if(!r.url().startsWith(url))return;
    const q=new URL(r.url());
    if(q.pathname.includes("/tracks/"))track.push(path.basename(q.pathname));
    if(q.pathname.endsWith("corridor-query"))bridge.push(q.searchParams.get("day"));
    if(q.pathname.endsWith("plans.json"))requests.push("date");
  });
  await ctx.route("**/*",route=>{
    const href=route.request().url();
    if(!href.startsWith(url))return route.abort();
    if(legacy&&href.includes("/corridor-query?"))return route.fulfill({status:404,body:""});
    return route.continue();
  });
  await p.addInitScript(()=>{
    localStorage.setItem("railway-atlas-map-settings-v1",JSON.stringify({panelVisible:false,showsNationalMetroOverview:false}));
    localStorage.setItem("railway-atlas-web-layers",JSON.stringify({baseLayer:"osm",showRail:false,showMetro:false}));
  });
  const ready=async()=>p.waitForFunction(()=>typeof state!=="undefined"&&state.map?.getZoom()&&state.routes?.length);
  await p.goto(url,{waitUntil:"domcontentloaded"});await ready();
  if(!live&&!legacy)await p.waitForFunction(()=>navigator.serviceWorker.controller?.state==="activated",null,{timeout:60000});
  assert.equal(track.length,0);assert.equal(requests.length,0);assert.equal(bridge.length,0);
  assert.match(await p.locator("#versionBadge").getAttribute("title"),/1\.1\.4.*构建 6/);
  async function shot(name){if(screen)await p.screenshot({path:path.join(screen,name+".png")})}
  async function search(query,key){
    await p.locator("#quickStation").click();
    await p.locator("#stationSearch").fill(query);
    await p.locator('[data-world-node="sample:'+key+'"]').click();
    await p.locator(".intl-board .intl-tools select").waitFor();
  }
  const date=p.locator(".intl-tools select"),no=p.locator(".intl-tools input"),result=p.locator(".intl-result");
  async function filter(train,day){
    await no.fill(train);await date.selectOption(day);
    const card=p.locator(".intl-board .departure-card[data-kind=departure]").filter({hasText:train}).first();
    await card.waitFor();return card;
  }
  async function lookup(train,day){
    const details=p.locator(".intl-lookup");
    if(!await details.evaluate(e=>e.open))await details.locator("summary").click();
    await p.locator(".intl-query select").selectOption(train);
    await p.locator(".intl-query input").fill(day);
    await p.locator(".intl-check").click();
  }
  async function ride(card,train,d,first,last,legs){
    await card.locator(".intl-play").scrollIntoViewIfNeeded();
    await p.evaluate(()=>{performance.clearResourceTimings();document.addEventListener("click",e=>{
      if(e.target.closest(".intl-play"))window.beginTravel=performance.now();
    },{once:true,capture:true})});
    await card.locator(".intl-play").click();
    await p.waitForFunction(train=>state.route?.train===train&&state.playbackTimer!=null,train);
    const val=await p.evaluate(()=>({time:performance.now()-window.beginTravel,train:state.route.train,
      date:state.route.serviceDate,n:state.route.legs.length,first:state.route.stops[0].departure,last:state.route.stops.at(-1).arrival,
      fetched:performance.getEntriesByType("resource").filter(r=>r.name.includes("/tracks/")).map(r=>({
        file:r.name.split("/").pop(),decodedBytes:r.decodedBodySize,transfer:r.transferSize,ms:Number(r.duration.toFixed(2))}))}));
    assert.deepEqual([val.date,val.first,val.last,val.n],[d,first,last,legs]);
    samples.push(val);
    await p.locator("#playJourney").click();await p.locator("#closePlayback").click();
  }
  await search("阿拉木图","ALM");
  const built=await filter("001Х","2026-12-31");
  assert.equal(track.length,0);assert.equal(requests.length,0);
  await lookup("001Х",live?"2027-01-05":"2026-12-31");
  const waitResult=async()=>p.waitForFunction(()=>{const e=document.querySelector(".intl-result");return e&&e.textContent&&!e.textContent.startsWith("正在")},null,{timeout:65000});
  await waitResult();
  const diagnosis=await result.innerText();
  assert.match(diagnosis,live?/哈铁站牌.*核对/:/日期包.*核对/);
  assert.equal(await date.inputValue(),live?"2027-01-05":"2026-12-31");
  if(live)assert.deepEqual(bridge,["2027-01-05","2027-01-05","2027-01-06"]);
  if(legacy){assert.deepEqual(bridge,["2026-12-31"]);assert.equal(await p.locator(".intl-check").innerText(),"查日期包")}
  if(!live)assert(requests.length>0);
  const fitting=await p.locator(".intl-board").evaluate(e=>e.scrollWidth<=e.clientWidth+1);
  assert(fitting,"overflow in date lookup");
  await shot(live?"live-lookup":legacy?"old-launcher":"date-lookup");
  if(!live&&!legacy){
    await lookup("001Х","2027-02-11");await waitResult();
    assert.match(await result.innerText(),/未收录/);assert.equal(await date.inputValue(),"2026-12-31");
    await p.evaluate(()=>AtlasPrefs.change("mode","cached"));
    assert(await p.locator(".intl-check").isDisabled());
    await p.evaluate(()=>AtlasPrefs.change("mode","online"));
    await p.waitForFunction(()=>!document.querySelector(".intl-check").disabled);
  }
  await p.locator(".intl-lookup summary").click();
  const when=live?"2027-01-05":"2026-12-31";
  await ride(built,"001Х",when,1125,2218,8);
  assert.equal(samples[0].fetched.length,1);
  assert.equal(samples[0].fetched[0].decodedBytes,catalog.trackFiles.steppe.bytes);
  await search("塔什干","TAS");
  await ride(await filter("001Ь","2027-01-01"),"001Ь","2027-01-01",881,2005,7);
  assert.deepEqual(samples[1].fetched,[]);
  if(!live&&!legacy){
    await ctx.setOffline(true);
    await p.reload({waitUntil:"domcontentloaded"});await ready();
    await search("奇姆肯特","SYM");
    await ride(await filter("001Х","2027-01-01"),"001Х","2027-01-01",390,778,3);
    await search("比什凯克","BIS");
    const other=await filter("317Щ","2027-01-02");
    await other.locator(".intl-play").click();
    await p.waitForFunction(()=>document.querySelector("#appToast").textContent.includes("未保存"));
    assert(!(await p.evaluate(()=>!!state.playbackTimer)));
    await ctx.setOffline(false);
    await ride(other,"317Щ","2027-01-02",1272,5828,42);
  }
  if(live){
    await p.reload({waitUntil:"domcontentloaded"});await ready();
    await search("奇姆肯特","SYM");
    await ride(await filter("001Х","2027-01-06"),"001Х","2027-01-06",390,778,3);
    assert.equal(bridge.length,3);
  }
  assert.deepEqual(errors,[]);
  if(screen)fs.writeFileSync(path.join(screen,"..",live?"portable-live.json":legacy?"legacy.json":"load-actual.json"),
    JSON.stringify({measure:"UI click to Playwright playback observation in ms, not network latency",diagnosis,bridge,track,samples,errors},null,2));
  console.log("PASS",live?"live desktop and restored next-day boarding":legacy?"old launcher day-pack fallback":"on-demand day pack, missing day, cached mode, offline reload, reconnect");
  console.log("PASS no tracks at startup or on station board, one route before playback, no second fetch on return");
  console.log("RESULT",samples.map(s=>[s.train,s.date,Math.round(s.time),s.fetched.length]));
  await ctx.close();
}).catch(e=>{console.error("FAIL",e.name,e.message.split("\n").slice(0,5).join(" ").slice(0,250),
  e.stack?.split("\n").filter(v=>/load-browser\.cjs/.test(v)).map(v=>v.split("load-browser.cjs:").pop()).join(" "));process.exitCode=1});
