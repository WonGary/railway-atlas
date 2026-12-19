// node browser-five.cjs <unpacked Web> <reference directory with 01..05> <new result directory> <width> <height>
const fs=require("node:fs"),path=require("node:path"),crypto=require("node:crypto"),{chromium}=require("playwright-core");
const [web,refs,out,w,h]=process.argv.slice(2),root=fs.realpathSync(web),viewport={width:+w,height:+h};
const origin="http://127.0.0.1:32685", sha=b=>crypto.createHash("sha256").update(b).digest("hex");
const urls={".html":"text/html; charset=utf-8",".js":"text/javascript",".mjs":"text/javascript",".css":"text/css",".svg":"image/svg+xml",".wasm":"application/wasm",".png":"image/png",".json":"application/json"};
const cases=[["01","前抚线","抚远"],["02","嘉镜线","镜铁山"],["03","延庆线","延庆"],["04","水红线","红果"],["05","韶山线","韶山"]],rows=[];
fs.mkdirSync(out);
const pauseLayout=p=>p.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(resolve)))));
function inspect(ref) {
  const m=state.map,c=LineFocus.active,offset=m.getContainer().getBoundingClientRect();
  const project=ll=>{const q=m.latLngToContainerPoint(ll);return [q.x+offset.x,q.y+offset.y];};
  const norm=pts=>JSON.stringify(pts.map(p=>[p.lat??p[0],p.lng??p[1]].map(n=>Math.round(n*1e5))));
  const actual=(c?.parts||[]).map(norm),pins=ref.pins.map(project);
  const pinLayers=Object.values(m._layers).filter(l=>l.options?.pane==="lineFocus"&&l.options.atlasFocusName&&l.getElement?.()?.isConnected);
  const pixelChrome=".left-rail,.right-panel,.topbar,.map-legend,.map-status,.line-focus-bar,.map-notice-window,.playback-bar,.footprint-bar,#uiShelf,.leaflet-control,#basemapCreditLine";
  const occluded=pins.flatMap(([x,y],i)=>{
    const el=document.elementFromPoint(x,y);
    if(!el)return [{station:ref.names[i],by:"outside"}];
    const cover=el.closest(pixelChrome);return cover?[{station:ref.names[i],by:cover.id||cover.className}]:[];
  });
  return {startMs:performance.now()-window.__qa.start,selected:c?.title,overview:c?.overview,actualNames:[...new Set(pinLayers.map(l=>l.options.atlasFocusName))],
    samePaths:JSON.stringify([...actual].sort())===JSON.stringify(ref.edges.map(norm).sort()),occluded,
    strokes:ref.edges.map(edge=>({points:edge.map(project),color:(c?.directory?c.backingStyle:c?.styleForPart)?.(actual.indexOf(norm(edge)))?.color||AtlasPrefs.value.focusColor})),
    stationInk:AtlasPrefs.value.focusColor,pins,zoom:m.getZoom(),center:[m.getCenter().lat,m.getCenter().lng]};
}
async function run(browser,[id,title,station]) {
  const r={id,title,station,viewport,started:new Date().toISOString(),browser:browser.version(),frames:[]};rows.push(r);
  const ctx=await browser.newContext({viewport,deviceScaleFactor:1,serviceWorkers:"block",locale:"zh-CN"});
  try{
    const ref=JSON.parse(fs.readFileSync(path.join(refs,id,"reference.json")));
    if(ref.title!==title||ref.station!==station)throw Error("reference identity mismatch");
    if(sha(fs.readFileSync(path.join(root,"station-directory/overviews",ref.bucket)))!==ref.sha256)throw Error("reference geometry changed; review it first");
    Object.assign(r,{names:ref.names,required:ref.names.length-1,knownMissing:ref.missingBaseSections,bucketSHA256:ref.sha256,
      rendererSHA256:sha(fs.readFileSync(path.join(root,"line-focus.js")))});
    await ctx.route("**/*",route=>{
      const u=new URL(route.request().url());if(u.origin!==origin)return route.abort();
      const f=path.resolve(root,"."+decodeURIComponent(u.pathname==="/"?"/index.html":u.pathname));
      if(!f.startsWith(root+path.sep)||!fs.statSync(f,{throwIfNoEntry:false})?.isFile())return route.fulfill({status:404,body:""});
      return route.fulfill({path:f,contentType:urls[path.extname(f)]||"application/octet-stream"});
    });
    const p=await ctx.newPage();p.setDefaultTimeout(5000);
    r.bootFailures=[];
    p.on("pageerror",e=>r.bootFailures.push(e.message.slice(0,160)));
    p.on("requestfailed",req=>{const u=new URL(req.url());if(u.origin===origin&&req.resourceType()==="script")r.bootFailures.push(u.pathname+": "+req.failure()?.errorText);});
    p.on("response",res=>{const u=new URL(res.url());if(u.origin===origin&&res.request().resourceType()==="script"&&res.status()>=400)r.bootFailures.push(u.pathname+": "+res.status());});
    await p.goto(origin,{waitUntil:"domcontentloaded"});
    await p.waitForFunction(()=>typeof state!=="undefined"&&!!state.map?.getPane("lineFocus")&&typeof StationMapBoard!=="undefined");
    const toggle=p.locator("#toggleWorkspace");if(await toggle.getAttribute("aria-expanded")!=="true")await toggle.click();
    await p.locator("button[data-view=stations]").click();await p.locator("#stationSearch").fill(station);
    await p.locator(`#directoryList [data-station="${station}"]`).click();const g=p.locator("#infoContent [data-directory-group=lines]");
    if(!await g.evaluate(el=>el.open))await g.locator(":scope > summary").click();
    const line=g.locator("summary").filter({hasText:new RegExp("^"+title+"\\s*·")});
    await line.evaluate(el=>{
      el.addEventListener("pointerdown",e=>{window.__qa={start:performance.now(),down:e.isTrusted}},{capture:true,once:true});
      el.addEventListener("click",e=>{if(window.__qa)window.__qa.click=e.isTrusted},{capture:true,once:true});
    });await line.click();r.trusted=await p.evaluate(()=>!!(window.__qa?.down&&window.__qa.click));
    if(!r.trusted)throw Error("missing trusted input");
    for(const [name,target] of [["五秒前",4530],["十二秒",12010]]){
      await p.evaluate(ms=>new Promise(ok=>setTimeout(ok,Math.max(0,ms-performance.now()+window.__qa.start))),target);
      const frame=await p.evaluate(inspect,ref);
      const file=id+"-"+name+".png",bytes=await p.screenshot({path:path.join(out,file)});
      r.frames.push({...frame,name,file,sha256:sha(bytes),endMs:await p.evaluate(()=>performance.now()-window.__qa.start)});
    }
    if(id==="05"&&viewport.width>=901){
      const legend=p.locator("#mapLegendDetails > summary");await legend.click();await pauseLayout(p);
      const opened=await p.evaluate(inspect,ref);const bytes=await p.screenshot({path:path.join(out,"05-图例展开.png")});
      r.legend={open:await p.locator("#mapLegendDetails").evaluate(el=>el.open),occluded:opened.occluded,pins:opened.pins,sha256:sha(bytes)};
      const start=await p.evaluate(()=>{for(let y=220;y<innerHeight*.7;y+=30)for(let x=innerWidth*.4;x<innerWidth*.7;x+=30)
        if([0,70].every(dx=>document.elementFromPoint(x+dx,y)?.closest("#map")))return [x,y];return null;});
      if(!start)throw Error("no unobstructed drag area");
      await p.mouse.move(...start);await p.mouse.down();await p.mouse.move(start[0]+65,start[1]+18,{steps:12});
      await p.waitForTimeout(120);await p.mouse.up();await pauseLayout(p);
      const camera=()=>p.evaluate(()=>({released:LineFocus.active?.cameraReleased===true,center:[state.map.getCenter().lat,state.map.getCenter().lng],zoom:state.map.getZoom()}));
      const before=await camera();await legend.click();await pauseLayout(p);const after=await camera();
      r.pan={moved:JSON.stringify(before.center)!==JSON.stringify(opened.center),released:before.released,preserved:JSON.stringify(before)===JSON.stringify(after)};
    }
  }catch(e){r.error=String(e.message).slice(0,480);}
  finally{await ctx.close();console.log(w,title,r.frames.map(f=>[Math.round(f.endMs),f.occluded]),r.error||"");}
}
(async()=>{const b=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER||"/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",headless:true});
  try{for(const c of cases)await run(b,c);}finally{await b.close();fs.writeFileSync(path.join(out,"五线截图记录.json"),JSON.stringify(rows,null,2)+"\n",{flag:"wx"});}
  if(rows.some(r=>r.error||r.frames.length!==2)||rows.length!==5)process.exitCode=2;
})().catch(e=>{console.error(e);process.exitCode=1;});
