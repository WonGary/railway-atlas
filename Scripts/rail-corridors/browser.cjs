// The test only serves the current checkout and uses a fresh browser profile.
const fs=require("node:fs"),assert=require("node:assert/strict"),path=require("node:path");
const {withBrowser}=require("../../Portable/check-history-network.cjs");
const images=process.env.CORRIDOR_SHOTS,dir=path.resolve(__dirname,"../../Web/station-directory/major/corridors");
require(dir+"/engine.js");
const engine=RailCorridors.create(require(dir+"/catalog.json"));
if(images)fs.mkdirSync(images,{recursive:true});
withBrowser(async({browser,url})=>{
 const errors=[];
 async function snap(p,name){if(images)await p.screenshot({path:path.join(images,name+'.png')})}
 async function page(width,sw=false,initial){
   const ctx=await browser.newContext({viewport:{width,height:width<600?844:850},
    timezoneId:"America/Los_Angeles",locale:"zh-CN",isMobile:width<600,hasTouch:width<600,serviceWorkers:sw?"allow":"block"});
   const p=await ctx.newPage();p.setDefaultTimeout(16000);
   p.on("pageerror",e=>{errors.push(e.name+": "+e.message.slice(0,120))});
   await ctx.route('**/*',r=>r.request().url().startsWith(url)?r.continue():r.fulfill({status:503,headers:{"Access-Control-Allow-Origin":"*"}}));
   await p.addInitScript(()=>{
     localStorage.setItem("railway-atlas-map-settings-v1",JSON.stringify({panelVisible:false,showsNationalMetroOverview:false}));
     localStorage.setItem("railway-atlas-web-layers",JSON.stringify({baseLayer:"osm",showRail:false,showMetro:false}));
   });
   if(initial)await initial(p);
   await p.goto(url,{waitUntil:'domcontentloaded'});await p.waitForFunction(()=>typeof state!=="undefined"&&state.map?.getZoom()&&state.routes?.length);
   return p;
 }
 async function station(p,query,code){
   await p.locator("#quickStation").click();await p.locator("#stationSearch").fill(query);
   await p.locator('[data-world-node="sample:'+code+'"]').click();
   await p.locator(".intl-board .intl-tools select").waitFor();
 }
 async function choose(p,day,train){
   const sel=p.locator(".intl-tools select");await sel.selectOption(day);
   await p.locator(".intl-tools input").fill(train);
   const card=p.locator('.intl-board article[data-kind=departure]').filter({hasText:train}).first();
   await card.waitFor();return card;
 }
 async function run(p,card,train,day,legs,first,last,start,end){
   await card.locator(".intl-play").click();
   await p.waitForFunction(train=>state.playbackTimer!=null&&state.route?.referenceSimulation&&state.route?.train===train,train);
   const read=()=>p.evaluate(()=>[state.route.train,state.route.serviceDate,state.route.legs.length,state.route.stops[0].name,state.route.stops.at(-1).name,
     state.route.stops[0].departure,state.route.stops.at(-1).arrival,state.playbackSeconds,state.playbackMarker.getLatLng().lat,state.playbackMarker.getLatLng().lng]);
   const a=await read();
   assert.deepEqual(a.slice(0,7),[train,day,legs,first,last,start,end]);
   await p.waitForTimeout(480);
   const b=await read();assert(b[7]>a[7]&&(b[8]!==a[8]||b[9]!==a[9]));
   await p.locator('#playJourney').click();
   await p.locator('#journeyProgress').evaluate(el=>{el.value=String(+el.min+.61*(+el.max-el.min));el.dispatchEvent(new Event('input',{bubbles:true}))});
   const c=await read();assert(c[7]>b[7]&&(b[8]!==c[8]||b[9]!==c[9]));
   assert(await p.evaluate(()=>state.playbackTimer===null&&state.route.source.note.includes("上车站 "+state.route.clockLabel)));
   if(p.viewportSize().width<600)assert(await p.locator('#infoPanel').isHidden());
   console.log('PASS',train,day,first,last,legs,'legs, playing, pause, seek and marker');
 }
 const p=await page(390);
 await p.locator("#quickStation").click();await p.locator("#intlRoutes summary").click();
 const list=p.locator('.intl-choice');await list.first().waitFor();assert.equal(await list.count(),31);
 const filter=p.locator('#intlChoices select');
 assert.equal(await filter.locator('option').count(),7);
 for(const cc of ['kz','kg','uz','by','tj','ru']){
   await filter.selectOption(cc);assert.equal(await list.count(),engine.entries.filter(r=>r.codes.includes(cc)).length);
 }
 await filter.selectOption("kz");await snap(p,'mobile-list');
 await list.filter({hasText:"001Х"}).first().click();
 const main=await choose(p,'2026-12-26','001Х');
 assert.equal(await p.locator('.intl-board article').count(),1);
 assert.match(await main.innerText(),/18:45/);
 await snap(p,'mobile-board');
 await main.locator('details summary').click();const calls=main.locator('.intl-call');
 assert.equal(await calls.count(),9);
 assert.match(await calls.nth(7).innerText(),/10:03.*10:53/);
 await calls.nth(5).click();
 await p.waitForFunction(()=>document.querySelector('.intl-board .departure-meta')?.textContent.includes('Shymkent'));
 assert.equal(await p.locator('.intl-tools input').inputValue(),'001Х');
 assert.equal(await p.locator('.intl-tools select').inputValue(),'2026-12-27');
 const mid=await choose(p,'2026-12-27','001Х');
 await mid.locator('.intl-destination').selectOption('7');assert.match(await mid.innerText(),/萨雷阿加什/);
 await mid.locator('.intl-destination').selectOption('8');
 await snap(p,'mobile-mid');
 await run(p,mid,'001Х','2026-12-27',3,'奇姆肯特','塔什干北站',390,778);
 await snap(p,'mobile-ride');await p.context().close();
 const desktop=await page(1270);
 const examples=[
  ['Almaty','ALM','001Х','2026-12-26',8,'阿拉木图2站','塔什干北站',1125,2218],
  ['Tashkent','TAS','001Ь','2026-12-27',7,'塔什干北站','阿拉木图2站',881,2005],
  ['Nurly Zhol','NUR','004Т','2026-12-26',3,'阿斯塔纳光明之路站','阿拉木图2站',787,1970],
  ['Бишкек','BIS','317Щ','2026-12-26',42,'比什凯克2站','莫斯科帕韦列茨站',1272,5828],
  ['杜尚别','DUS','329Щ','2026-12-26',11,'杜尚别1站','阿特劳',785,3480],
  ['明斯克','MIN','722Б','2026-12-26',4,'明斯克客站','莫斯科白俄罗斯站',376,795],
  ['莫斯科白俄罗斯站','MBE','717М','2026-12-26',4,'莫斯科白俄罗斯站','明斯克客站',378,818],
  ['Saint Petersburg','SPB','755А','2026-12-26',4,'圣彼得堡莫斯科站','莫斯科列宁格勒站',400,651],
  ['撒马尔罕','SMK','762Ж','2026-12-27',2,'撒马尔罕','布哈拉1站',513,610]
 ];
 for(const [q,k,no,day,...rest] of examples){
   await station(desktop,q,k);const card=await choose(desktop,day,no);
   if(k==='ALM')await snap(desktop,'desktop-board');
   if(k==='DUS')assert.match(await card.innerText(),/区间示例/);
   await run(desktop,card,no,day,...rest);
   if(k==='BIS'){
    await desktop.locator("#workspacePanel").waitFor({state:"hidden"});
    await desktop.locator("#toggleWorkspace").click();
    await desktop.locator('#routeFrom').selectOption('25');
    assert.deepEqual(await desktop.evaluate(()=>[state.route.serviceDate,state.route.stops[0].departure,state.route.clockLabel,
      state.route.source.note.includes('上车站 UTC+3。'),state.route.stops.at(-1).arrival]),['2026-12-28',1084,'UTC+3',true,2768]);
    console.log('PASS 317Щ range recentered at Orenburg rail clock');
   }
 }
 const ready=await desktop.evaluate(()=>CorridorBoard.relevant({lat:47.1294866,lon:51.9568349}));
 assert(ready);
 for(const k of ['ATY','ILE','PEN','SAM','DOS','KUL','ALM']){
   // Only position the viewport. The production station layer must
   // create its own marker without a network response.
   const pin=engine.pins.find(v=>v.code===k);
   await desktop.evaluate(pin=>{
     if(state.playbackVisible)leaveJourney();
     setWorkspaceOpen(false);document.getElementById("infoPanel").hidden=true;
     if(!document.getElementById('showRail').checked)document.getElementById('showRail').click();
     state.map.setView([pin.lat,pin.lon],13,{animate:false});state.map.invalidateSize();
   },pin);
   await desktop.waitForFunction(pin=>Object.values(state.map._layers).some(layer=>
     layer.options?.className==="intl-station-pin"&&layer.getLatLng().equals([pin.lat,pin.lon])),pin);
   const xy=await desktop.evaluate(pin=>{
     const mark=Object.values(state.map._layers).find(layer=>
       layer.options?.className==="intl-station-pin"&&layer.getLatLng().equals([pin.lat,pin.lon]));
     const point=state.map.latLngToContainerPoint(mark.getLatLng()),box=state.map.getContainer().getBoundingClientRect();
     return [box.left+point.x,box.top+point.y];
   },pin);
   await desktop.mouse.click(...xy);
   await desktop.waitForFunction(en=>document.querySelector('.intl-board .departure-meta')?.textContent.includes(en),pin.english);
   if(k==='ATY')assert.equal(await desktop.locator(".intl-board .intl-play").count(),0);
   if(k==="ILE")await snap(desktop,"bundled-map-pin");
   console.log("PASS map click on offline station marker",k,pin.osm);
 }
 await desktop.evaluate(()=>document.getElementById('showRail').click());
 assert(await desktop.evaluate(()=>!Object.values(state.map._layers).some(l=>l.options?.className==="intl-station-pin")));
 console.log("PASS hidden railway layer removes all local station markers");
 await desktop.context().close();
 for(const type of ["date","close","corrupt"]){
   let unblock,started;
   const gate=new Promise(res=>unblock=res), requested=new Promise(res=>started=res);
   const t=await page(1200,false,async p=>{
     await p.route("**/major/corridors/tracks/steppe-*.json",async route=>{
       started();await gate;
       if(type==="corrupt")await route.fulfill({status:200,contentType:"application/json",body:"{}"});
       else await route.continue();
     });
   });
   if(type!=="date"){
     await t.evaluate(()=>{
       const base=state.routes.find(v=>v.geometryAvailable&&v.stops.length>1);
       if(!base)throw Error("no baseline");
       displayTimetableJourney(base);
     });
   }
   await station(t,'Almaty','ALM');
   const card=await choose(t,'2026-12-26','001Х');
   const prior=await t.evaluate(()=>state.route?.id);
   await card.locator('.intl-play').click();await requested;
   if(type==='date')await t.locator('.intl-tools select').selectOption('2026-12-27');
   if(type==='close')await t.locator('#closePlayback').click();
   unblock();await t.waitForTimeout(650);
   if(type==='corrupt'){
     await t.waitForFunction(()=>document.querySelector('#appToast').textContent.includes('版本不同'));
     assert.equal(await t.evaluate(()=>state.route?.id),prior);
   }
   assert(await t.evaluate(()=>!state.playbackTimer&&!state.route?.referenceSimulation));
   if(type==='close')assert(await t.evaluate(()=>!state.playbackVisible&&state.route===null));
   await t.context().close();console.log("PASS no unintended start after",type);
 }
 const off=await page(1180,true);
 await off.waitForFunction(()=>navigator.serviceWorker.controller?.state==="activated",null,{timeout:65000});
 await off.locator("#quickStation").click();await off.locator("#intlRoutes summary").click();
 await off.locator(".intl-save").click();
 await off.waitForFunction(()=>document.querySelector(".intl-save")?.textContent.includes("已保存"),null,{timeout:25000});
 await off.context().setOffline(true);
 await off.reload({waitUntil:"domcontentloaded"});
 await off.waitForFunction(()=>typeof state!=="undefined"&&state.map?.getZoom()&&state.routes?.length);
 await station(off,'阿拉木图','ALM');
 await run(off,await choose(off,'2026-12-26','001Х'),'001Х','2026-12-26',8,'阿拉木图2站','塔什干北站',1125,2218);
 await off.context().close();console.log("PASS offline reload with service worker");
 assert.deepEqual(errors,[]);
}).catch(e=>{console.error(e.name,e.message.split('\n').slice(0,4).join(' ').slice(0,225),e.stack?.split('\n').find(l=>l.includes("browser.cjs:"))?.split('browser.cjs:').pop());process.exitCode=1});
