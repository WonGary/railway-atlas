// Exercise real downloads and file inputs in isolated Chromium profiles; no remote requests are allowed.
const fs=require("node:fs"), path=require("node:path"), crypto=require("node:crypto");
const {isDeepStrictEqual:same}=require("node:util"), {chromium}=require("playwright-core");
const [root,resultFile]=process.argv.slice(2), origin="http://127.0.0.1:32683", web=path.resolve(root);
const sha=b=>crypto.createHash("sha256").update(b).digest("hex");
const nativeSample=fs.readFileSync(path.join(__dirname,"../Config/default-config.json"));
const report={started:new Date().toISOString(),webSHA256:sha(fs.readFileSync(path.join(web,"map-preferences.js"))),nativeSampleSHA256:sha(nativeSample),runs:[]};
const ext={".html":"text/html; charset=utf-8",".css":"text/css",".js":"application/javascript",".mjs":"application/javascript",".json":"application/json",".svg":"image/svg+xml",".png":"image/png",".wasm":"application/wasm"};
const switches=["showRail","showMetro","showConstruction"], allOn=Object.fromEntries(switches.map(s=>[s,true])),allOff=Object.fromEntries(switches.map(s=>[s,false]));
const marker="ONLY_MAP_TEST_9C7";
async function profile(browser,width){
  const ctx=await browser.newContext({viewport:{width,height:900},serviceWorkers:"block",acceptDownloads:true});
  await ctx.route("**/*",async r=>{
    const u=new URL(r.request().url());if(u.origin!==origin)return r.abort();
    const f=path.resolve(web,"."+decodeURIComponent(u.pathname==="/"?"/index.html":u.pathname));
    if(!f.startsWith(web+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile())return r.fulfill({status:404,body:""});
    return r.fulfill({path:f,contentType:ext[path.extname(f)]||"application/octet-stream"});
  });
  const p=await ctx.newPage();p.setDefaultTimeout(4500);
  const ready=()=>p.waitForFunction(()=>typeof state!=="undefined" && !!state.routes?.length && !!document.querySelector("#exportMapSettings").onclick);
  await p.goto(origin,{waitUntil:"domcontentloaded"});await ready();
  const L=s=>p.locator(s);
  async function nav(tab){
    if(await L("#toggleWorkspace").getAttribute("aria-expanded")!=="true")await L("#toggleWorkspace").click();
    await L(`button[data-view="${tab}"]`).click();
  }
  async function unfold(s){
    const ds=await L(s).evaluate(el=>{let r=[],n=el.parentElement;while(n){if(n.tagName==="DETAILS"&&!n.open)r.unshift(n.querySelector(":scope > summary").textContent);n=n.parentElement;}return r;});
    for(const text of ds)await p.locator("summary").filter({hasText:text}).filter({visible:true}).first().click();
  }
  async function setLayers(values){
    await nav("layers");await unfold("#showRail");
    for(const k of switches)if(k in values)await L("#"+k).setChecked(values[k]);
  }
  async function take(raw=false){
    await nav("settings");await unfold("#exportMapSettings");
    const [d]=await Promise.all([p.waitForEvent("download"),L("#exportMapSettings").click()]);
    if(d.suggestedFilename()!=="铁道漫游-地图设置.json")throw Error("unexpected download name");
    const bytes=fs.readFileSync(await d.path());return raw?bytes:JSON.parse(bytes);
  }
  async function load(data,raw=false){
    await nav("settings");await unfold("#exportMapSettings");
    // Observe the result of THIS file change even when successive messages are identical.
    await p.evaluate(()=>{window.__mapTransferDone=false;const node=document.querySelector("#appToast");const o=new MutationObserver(()=>{
      if(node.textContent){window.__mapTransferDone=true;o.disconnect();}
    });o.observe(node,{childList:true,characterData:true,subtree:true});});
    await L("#importMapSettings").setInputFiles({name:"settings-qa.json",mimeType:"application/json",buffer:Buffer.from(raw?data:JSON.stringify(data))});
    await p.waitForFunction(()=>window.__mapTransferDone);
    return L("#appToast").textContent();
  }
  const stateOf=()=>p.evaluate(keys=>({switches:Object.fromEntries(keys.map(k=>[k,document.getElementById(k).checked])),
    actual:[state.showMetro,state.showConstruction],base:document.getElementById("baseLayer").value,
    appearance:document.getElementById("pref-mapAppearance").value,focus:document.getElementById("pref-focusColor").value.toUpperCase(),
    surface:document.getElementById("pref-surfaceMode").value}),switches);
  return {ctx,p,nav,L,ready,unfold,setLayers,take,load,stateOf};
}
async function run(browser,width){
  const rec={width,checks:[]};report.runs.push(rec);
  const ck=(name,actual,want)=>rec.checks.push({name,pass:same(actual,want),...(!same(actual,want)?{actual,want}:{})});
  let from,to;
  try{
    from=await profile(browser,width);await from.setLayers(allOff);
    await from.L("#baseLayer").selectOption("esri-hybrid");await from.L("#pref-mapAppearance").selectOption("light");
    await from.nav("settings");await from.unfold('[data-focus-ink="#008778"]');await from.L('[data-focus-ink="#008778"]').click();
    await from.p.evaluate(t=>{state.keys.gpt=t+"-key";state.keys.claude=t+"-other";state.turns.push({role:"user",text:t+"-chat"});
      localStorage.setItem("qa-private-only",t+"-private");},marker);
    const downloaded=await from.take(true),saved=JSON.parse(downloaded);
    ck("download stores three disabled layers",saved.layerVisibility,allOff);
    ck("download includes safe basemap and map appearance",[saved.baseLayer,saved.mapPreferences.mapAppearance,saved.mapPreferences.focusColor],["esri-hybrid","light","#008778"]);
    ck("no secret or conversation marker in download",JSON.stringify(saved).includes(marker),false);
    await from.ctx.close();from=null;
    to=await profile(browser,width);ck("fresh profile layers",(await to.stateOf()).switches,allOn);
    await to.load(downloaded,true);const initial=await to.stateOf();
    ck("import updates three controls",initial.switches,allOff);ck("import updates live drawing flags",initial.actual,[false,false]);
    ck("basemap appearance and ink restored",[initial.base,initial.appearance,initial.focus],["esri-hybrid","light","#008778"]);
    await to.p.reload({waitUntil:"domcontentloaded"});await to.ready();ck("restored layer switches survive reload",(await to.stateOf()).switches,allOff);
    ck("re-export matches source backup",await to.take(),saved);
    await to.setLayers({showRail:false,showMetro:true,showConstruction:false});
    await to.load({version:1,mapPreferences:{...saved.mapPreferences,mapAppearance:"dark"},baseLayer:"osm"});
    ck("old v1 preserves local switches",(await to.stateOf()).switches,{showRail:false,showMetro:true,showConstruction:false});
    const before=await to.take();
    const invalid=[
      ["unavailable web basemap",{...before,baseLayer:"unknown-test",mapPreferences:{...before.mapPreferences,mapAppearance:"light"}}],
      ["wrong layer switch type",{...before,layerVisibility:{showRail:"no"},mapPreferences:{focusColor:"#ABCDEF"}}],
      ["corrupt map colour",{...before,mapPreferences:{focusColor:"abc"}}],
      ["unrelated passport",{version:1,journeys:[]}],["unsupported version",{...before,version:99}],
      ["wrong native map shape",{version:1,map:[]}],["oversize"," ".repeat(1048577),true],["invalid JSON","{",true]
    ];
    for(const [label,data,raw] of invalid){
      const msg=await to.load(data,raw);
      ck("reject without mutation: "+label,!msg.includes("已导入")&&same(await to.take(),before),true);
      if(!same(await to.take(),before))await to.load(before);
    }
    const native={version:1,map:{mode:"apple",basemapStyle:"hybrid",satelliteBasemapSource:"esri"},
      interface:{surfaceMode:"textOnly",uiScale:1.1,fontScale:1.3,assistantFontScale:1.55,satelliteLabelScale:1.35,buttonScale:0.75,panelScale:1.2,spacingScale:0.8},rendering:{focusColor:"#8057AB"},layers:{showsLabels:false},
      assistant:{apiKey:marker+"-native",endpoint:"https://example.invalid/"+marker},privateText:marker};
    await to.load(native);const translated=await to.take();
    ck("native text-only, Esri hybrid, scale and labels",[translated.mapPreferences.surfaceMode,translated.baseLayer,translated.mapPreferences.uiScale,translated.mapPreferences.showsLabels],
      ["text","esri-hybrid",1.1,false]);
    ck("independent sizes survive native import and web export",["fontScale","buttonScale","panelScale","spacingScale","assistantFontScale","satelliteLabelScale"].map(k=>translated.mapPreferences[k]),[1.3,.75,1.2,.8,1.55,1.35]);
    ck("native unrelated fields never enter export",JSON.stringify(translated).includes(marker),false);
    const previousBase=(await to.stateOf()).base;
    const note=await to.load({version:1,map:{mode:"apple",basemapStyle:"satellite",satelliteBasemapSource:"custom",customSatelliteTileTemplate:"https://example.invalid/{z}/{x}/{y}?token="+marker},rendering:{focusColor:"#BE4771"}});
    const partial=await to.take();
    ck("unsupported native source is reported without replacing current base",[partial.baseLayer,partial.mapPreferences.focusColor,/底图/.test(note),JSON.stringify(partial).includes(marker)],[previousBase,"#BE4771",true,false]);
    for (const single of switches) {
      const mix={...allOff,[single]:true};
      await to.setLayers(mix);const sample=await to.take(true);await to.setLayers(allOn);await to.load(sample,true);
      const active=await to.stateOf(), attached=await to.p.evaluate(()=>state.map.hasLayer(state.metroLayer));
      ck("only "+single+" enabled: file, controls and active metro layer",
        [JSON.parse(sample).layerVisibility,active.switches,active.actual,attached],[mix,mix,[mix.showMetro,mix.showConstruction],mix.showMetro]);
    }
    const atStart=await to.take(), nativeNote=await to.load(nativeSample,true), actual=await to.take(), example=JSON.parse(nativeSample);
    ck("bundled native config: supported fields imported; Apple standard map and web-only settings preserved",
      [actual.mapPreferences.focusColor,actual.mapPreferences.surfaceMode,actual.mapPreferences.categories,actual.baseLayer,actual.layerVisibility,actual.mapPreferences.mapAppearance,nativeNote.includes("保留当前底图")],
      [example.rendering.focusColor,example.interface.surfaceMode,example.layers.categories,atStart.baseLayer,atStart.layerVisibility,atStart.mapPreferences.mapAppearance,true]);
    for (const bad of [{version:1,mapPreferences:{unrelated:true}},{version:1,map:{basemapStyle:"standard",standardBasemapSource:false},rendering:{focusColor:"#123456"}}]){
      const msg=await to.load(bad);ck("reject unmapped fields or malformed native source: "+Object.keys(bad)[1],!msg.includes("已导入")&&same(await to.take(),actual),true);
    }
  }catch(e){rec.error=e.message;}finally{if(from)await from.ctx.close();if(to)await to.ctx.close();}
}
(async()=>{const b=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER||"/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",headless:true});
  report.browser=b.version();try{for(const w of [1240,390])await run(b,w);}finally{await b.close();}
})().catch(e=>report.error=e.message).finally(()=>{report.ended=new Date().toISOString();report.pass=!report.error&&report.runs.length===2&&report.runs.every(r=>!r.error&&r.checks.length===28&&r.checks.every(c=>c.pass));
  fs.writeFileSync(resultFile,JSON.stringify(report,null,2)+"\n",{flag:"wx"});for(const r of report.runs)console.log(r.width,r.checks.filter(c=>c.pass).length+"/"+r.checks.length,r.error||"",r.checks.filter(c=>!c.pass).map(c=>c.name));
  if(!report.pass)process.exitCode=1;});
