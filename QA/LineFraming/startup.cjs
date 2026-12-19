// Local HTTP, fresh browser context per case. Measure station entry, not unrelated travel readiness.
const fs=require("node:fs"),{performance}=require("node:perf_hooks"),{chromium}=require("playwright-core");
const [origin,variant,file]=process.argv.slice(2);
const cases=[["前抚线","抚远",5,5],["嘉镜线","镜铁山",3,4],["延庆线","延庆",1,1],["水红线","红果",16,18],["韶山线","韶山",1,1]];
const reports=[];
async function run(browser,w,mode,[title,station,want,total]){
  const ctx=await browser.newContext({viewport:{width:w,height:w===390?844:900},locale:"zh-CN",serviceWorkers:"block"});
  const r={w,mode,title,station,want,total,js:[],errors:[],events:[],passed:false};reports.push(r);
  let release,held=false,core=0,allowReload=false,phase="navigation";
  const barrier=new Promise(res=>{release=res;});
  await ctx.addInitScript(()=>{localStorage.setItem("railway-atlas-web-layers",JSON.stringify({baseLayer:"osm",showRail:true,showMetro:false,showConstruction:false,routeID:"qa-route"}));});
  try{
    await ctx.route("**/*",async route=>{
      const u=new URL(route.request().url());
      if(u.origin!==origin)return route.abort();
      if(u.pathname==="/line-focus.js"){
        core++;if(!allowReload&&(mode==="permanent"||(mode==="once"&&core===1)))return route.fulfill({status:503,body:""});
      }
      if(mode==="hold"&&u.pathname==="/data/railway-experience-corridors.json"){held=true;await barrier;}
      return route.continue().catch(()=>{});
    });
    const p=await ctx.newPage();p.setDefaultTimeout(3500);
    p.on("response",res=>{const u=new URL(res.url());if(u.origin!==origin)return;
      if(u.pathname==="/line-focus.js")r.js.push(res.status());
      if(/^\/station-directory\/overviews\/\d+\.json$/.test(u.pathname))r.events.push([u.pathname,res.status()]);
    });
    p.on("pageerror",e=>r.errors.push(e.message.slice(0,170)));
    const now=performance.now();await p.goto(origin,{waitUntil:"domcontentloaded",timeout:12000});
    r.domMs=Math.round(performance.now()-now);
    if(mode==="permanent"){
      phase="error feedback";
      const retry=p.getByRole("button",{name:"重新打开地图",exact:true});
      await retry.waitFor({state:"visible",timeout:2500});
      r.message=await p.locator("#mapDataError").innerText();
      r.beforeManualRequests=core;
      if(!r.message.includes("线路")||core!==2)throw Error("missing actionable feedback or retries not bounded");
      allowReload=true;await retry.click();await p.waitForFunction(()=>typeof LineFocus!=="undefined"&&typeof state!=="undefined"&&!!state.map?.getPane("lineFocus"));
    }
    phase="search";const toggle=p.locator("#toggleWorkspace");
    if(await toggle.getAttribute("aria-expanded")!=="true")await toggle.click();
    await p.locator("button[data-view=stations]").click();
    await p.locator("#stationSearch").fill(station);await p.locator(`#directoryList [data-station="${station}"]`).click();
    phase="station line"; const group=p.locator("#infoContent [data-directory-group=lines]");
    if(!await group.evaluate(e=>e.open))await group.locator(":scope > summary").click();
    const line=group.locator("summary").filter({hasText:new RegExp("^"+title+"\\s*·")});
    await line.evaluate(e=>e.addEventListener("pointerdown",v=>{if(v.isTrusted)window.__stationClick=performance.now();},{once:true,capture:true}));
    await line.click();
    phase="line layer";await p.waitForFunction(({title,want,total})=>{
      const c=LineFocus.active;
      return c?.title===title&&c.overview?.sections===want&&c.overview.totalSections===total&&c.parts.length>0&&
        document.querySelector("#lineFocusNote")?.textContent.includes(`${want}/${total}`)&&
        [...document.querySelectorAll(".leaflet-lineFocus-pane svg path")].some(el=>el.getAttribute("d")?.length>12);
    },{title,want,total},{timeout:5000});
    const snap=()=>p.evaluate(()=>({clickMs:Math.round(performance.now()-window.__stationClick),corridor:!!state.corridor,
      base:document.querySelector("#baseLayer").value,attached:state.map.hasLayer(state.baseLayers.osm),rail:document.querySelector("#showRail").checked,
      metro:state.showMetro,construction:state.showConstruction,selected:LineFocus.active.title,
      note:document.querySelector("#lineFocusNote").textContent,controls:state.map.getContainer().querySelectorAll(".leaflet-control-zoom").length}));
    r.ready=await snap();r.held=held;
    if(mode==="hold"){
      // Make a real layer choice while the unrelated file is pending, then observe late completion.
      const layer=p.locator("#baseLayer");
      await layer.evaluate(e=>{e.value="esri-satellite";e.dispatchEvent(new Event("change",{bubbles:true}));});
      release();await p.waitForFunction(()=>state.corridor&&state.routes.length>0);
      r.after=await p.evaluate(()=>({base:document.querySelector("#baseLayer").value,line:LineFocus.active?.title,
        stored:JSON.parse(localStorage.getItem("railway-atlas-web-layers")).routeID,attached:state.map.hasLayer(state.baseLayers["esri-satellite"])}));
    }
    const boot=r.ready;
    r.passed=Number.isFinite(boot.clickMs)&&boot.clickMs<=5000&&boot.base==="osm"&&boot.attached&&boot.rail&&
      !boot.metro&&!boot.construction&&boot.controls===1&&r.errors.length===0&&r.events.some(e=>e[1]===200)&&
      (mode!=="hold"||(held&&!boot.corridor&&r.after.base==="esri-satellite"&&r.after.line===title&&r.after.attached&&r.after.stored==="qa-route"))&&
      (mode!=="once"||JSON.stringify(r.js)===JSON.stringify([503,200]))&&
      (mode!=="permanent"||JSON.stringify(r.js)===JSON.stringify([503,503,200]));
  }catch(e){r.failure=phase+": "+e.message.slice(0,280);}
  finally{release();r.coreRequests=core;await ctx.close();console.log(variant,w,mode,title,r.passed,r.ready?.clickMs,r.failure||"",r.js.join(","));}
}
(async()=>{
  const browser=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER||"/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",headless:true});
  try{
    if(variant==="base"){for(const mode of ["healthy","hold","once","permanent"])await run(browser,1440,mode,cases[3]);}
    else{
      for(const w of [1440,390]){
        for(const c of cases)await run(browser,w,"hold",c);
        for(const mode of ["healthy","once","permanent"])await run(browser,w,mode,cases[3]);
      }
    }
  }finally{await browser.close();fs.writeFileSync(file,JSON.stringify({at:new Date().toISOString(),variant,version:browser.version(),reports},null,2)+"\n",{flag:"wx"});}
  if(reports.some(r=>!r.passed))process.exitCode=2;
})().catch(e=>{console.error(e);process.exitCode=1;});
