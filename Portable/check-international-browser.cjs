// Exercise the real station and departure buttons, including delayed and
// ambiguous route responses. The timetable is the shipped French schedule.
const fs=require("node:fs"),path=require("node:path"),assert=require("node:assert/strict");
const {withBrowser}=require("./check-history-network.cjs");
const route=JSON.parse(fs.readFileSync(path.join(__dirname,"fixtures/osm-route-c13-22786191.geojson")));
const rows=value=>({results:{bindings:value.map(row=>Object.fromEntries(Object.entries(row).map(([key,value])=>[key,{value}])))}});
const fixture={name:"C13 · Cannes → Menton",ref:"C13",to:"Menton",kind:"train",op:"SNCF",r:"https://www.openstreetmap.org/relation/22786191"};
const base=process.env.ATLAS_CHECK_SHOTS;
withBrowser(async({browser,url})=>{
 for(const mode of ["desktop","phone","cancel","ambiguous","shared","timeout"]){
   const page=await browser.newPage({viewport:["desktop"].includes(mode)?{width:1370,height:900}:{width:390,height:844},locale:"fr-FR",timezoneId:"Europe/Paris",serviceWorkers:"block"});
   page.setDefaultTimeout(18000);
   const errors=[],requests=[];
   page.on("pageerror",e=>errors.push(e.name+": "+e.message.slice(0,100)));
   const headers={"Access-Control-Allow-Origin":"*"};
   let gate;
   const late=new Promise(r=>gate=r);
   await page.route("**/*",async req=>{
     const u=new URL(req.request().url());
     if(u.origin===new URL(url).origin)return req.continue();
     if(u.hostname==="qlever.dev"){
       const query=u.searchParams.get("query");
       const ordered=query?.match(/SELECT \?idx \?way \?g WHERE \{ m:(\d+) m:member/);
       if(ordered){
         const id=ordered[1];
         requests.push(id);
         if(mode==="timeout"){
           await new Promise(done=>setTimeout(done,480));
         }
         if(mode==="cancel")await late;
         const line=route.geometry.coordinates.map(([x,y])=>[x,y+(mode==="ambiguous" && id==="999999" ? .000025 : 0)]);
         const cut=Math.floor(line.length/2);
         const parts=[line.slice(0,cut+1),line.slice(cut).reverse()];
         const entries=parts.map((part,i)=>({idx:String(i+36),way:"https://www.openstreetmap.org/way/"+(i+10),g:"LINESTRING("+part.map(p=>p.join(" ")).join(",")+")"}));
         return req.fulfill({headers,json:rows(entries)}).catch(()=>{});
       }
       const service=query?.includes("SELECT DISTINCT ?r ?kind");
       const response=service?rows(["ambiguous","shared"].includes(mode)?[fixture,{...fixture,r:"https://www.openstreetmap.org/relation/999999"}]:[fixture]):
        rows([{n:"Beaulieu-sur-Mer",ptCoord:"POINT(7.331631 43.706692)",category:"rail",pt:"station",st:"https://www.openstreetmap.org/node/1234567",op:"SNCF"}]);
       return req.fulfill({headers,json:response});
     }
     return req.fulfill({headers,status:503});
   });
   await page.addInitScript(()=>{
     const base=Date.parse("2026-12-24T15:00:00Z");Date.now=()=>base+Math.floor(performance.now());
     localStorage.setItem("railway-atlas-web-layers",JSON.stringify({baseLayer:"osm",showRail:false,showMetro:false}));
     localStorage.setItem("railway-atlas-map-settings-v1",JSON.stringify({panelVisible:false,showsNationalMetroOverview:false}));
   });
   await page.goto(url,{waitUntil:"domcontentloaded"});
   await page.waitForFunction(()=>typeof state!=="undefined"&&state.map?.getZoom()&&state.corridor);
   await page.locator("#quickStation").click();
   await page.locator("#stationSearch").fill("Beaulieu-sur-Mer");
   await page.locator('[data-world-node="fr:StopArea:OCE87756379"]').click();
   const major=page.locator(".major-board").first();
   await page.waitForFunction(()=>document.querySelector(".operations-body")?.textContent.includes("Cannes")&&document.querySelector(".major-board article"));
   await major.locator("input[type=search]").fill("86075");
   const row=major.locator("article").filter({hasText:"86075"}).first();
   await row.waitFor();
   await row.scrollIntoViewIfNeeded();
   await row.getByText("往 Menton",{exact:true}).waitFor({state:"visible"});
   assert.match(await row.textContent(),/Menton/);
   if(base&&mode==="phone")await page.screenshot({path:path.join(base,"station-phone.png")});
   if(mode==="timeout")await page.evaluate(()=>{
     const timer=window.setTimeout;
     window.setTimeout=(callback,delay,...args)=>timer(callback,delay===15000?80:delay,...args);
   });
   await row.getByRole("button",{name:"从本站开始沿线旅行"}).click();
   if(mode==="cancel"){
     for(let i=0;i<40&&!requests.length;i++)await page.waitForTimeout(60);
     assert.equal(requests.length,1);
     await major.locator('select[aria-label="车站当地日期"]').selectOption("1");
     gate();await page.waitForTimeout(450);
     assert.equal(await page.evaluate(()=>state.playbackTimer==null),true);
     console.log("PASS changed date cancels pending start");
   }else if(mode==="timeout"){
     await page.waitForFunction(()=>document.getElementById("appToast").textContent.includes("线路查询超时"));
     assert.equal(await page.evaluate(()=>state.playbackTimer==null),true);
     console.log("PASS request timeout states the reason and does not start");
   }else if(mode==="ambiguous"){
     await page.waitForFunction(()=>document.body.textContent.includes("多个同样接近"));
     assert.equal(requests.length,2);
     assert.equal(await page.evaluate(()=>state.playbackTimer==null),true);
     console.log("PASS equally close candidates do not start");
   }else{
     await page.waitForFunction(()=>state.playbackTimer!=null&&state.route?.train==="86075"&&state.route?.geometryAvailable);
     const actual=await page.evaluate(()=>[state.route.serviceDate,state.route.train,state.route.stops[0].name,state.route.stops.at(-1).name,state.route.legs.length,state.route.stops[0].departure,state.route.stops.at(-1).arrival,state.playbackVisible]);
     assert.deepEqual(actual,["2026-12-24","86075","Beaulieu-sur-Mer","Menton",6,1265,1297,true]);
     assert.deepEqual(requests,mode==="shared"?["22786191","999999"]:["22786191"]);
     await page.waitForTimeout(380);
     const clear=await page.evaluate(()=>{
       const toast=document.getElementById("appToastWindow").getBoundingClientRect();
       const bar=document.getElementById("playbackBar").getBoundingClientRect();
       return {a:toast.bottom,b:bar.top,size:getComputedStyle(document.documentElement).getPropertyValue("--playback-clearance"),bottom:getComputedStyle(document.getElementById("appToastWindow")).bottom,css:document.body.matches(":has(#playbackBar:not([hidden],[data-ui-folded]))"),height:innerHeight,ok:toast.bottom<=bar.top || bar.bottom<=toast.top};
     });
     console.log("Player and toast",mode,clear.a,clear.b);assert(clear.ok,"departure feedback covers the player");
     if(base)await page.screenshot({path:path.join(base,"ride-"+mode+".png")});
     if(mode==="phone")assert(await page.locator("#infoPanel").isHidden());
     await page.locator("#playJourney").click();
     assert.equal(await page.evaluate(()=>state.playbackTimer==null),true);
     await page.locator("#journeyProgress").evaluate(input=>{
       input.value=String(Number(input.min)+(Number(input.max)-Number(input.min))*.6);
       input.dispatchEvent(new Event("input",{bubbles:true}));
     });
     const moved=await page.evaluate(()=>({seconds:state.playbackSeconds,marker:state.playbackMarker?.getLatLng().lat}));
     assert(moved.seconds>1265*60&&moved.seconds<1297*60&&Number.isFinite(moved.marker));
     if(mode==="desktop"){
       await page.locator("#libraryTrain").fill("NO-SUCH-TRAIN");
       await page.waitForFunction(()=>document.querySelector(".prior-selection-note")?.textContent.includes("86075"));
       assert(await page.evaluate(()=>!state.playbackTimer&&state.route?.train==="86075"));
     }
     console.log("PASS",mode,actual.join(" / "),"movement, pause and scrub",moved.seconds);
   }
   assert.deepEqual(errors,[]);
   await page.close();
 }
}).catch(e=>{console.error(e);process.exitCode=1});
