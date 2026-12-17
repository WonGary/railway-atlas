// node station-sheet.cjs <loopback URL> <reference dir> <new output dir> <baseline|candidate>
const fs=require("node:fs"), path=require("node:path"), crypto=require("node:crypto"), assert=require("node:assert/strict");
const {chromium}=require("playwright-core");
const [url,refs,out,mode]=process.argv.slice(2), base=new URL(url), sha=b=>crypto.createHash("sha256").update(b).digest("hex");
assert.equal(base.hostname,"127.0.0.1"); assert.ok(["baseline","candidate"].includes(mode));fs.mkdirSync(out);
const ids=["01","02","03","04","05","06"], rows=[];
const frame=async page=>page.evaluate(()=>new Promise(ok=>requestAnimationFrame(()=>requestAnimationFrame(ok))));
function inspect(ref){
  const m=state.map, current=LineFocus.active, mapRect=m.getContainer().getBoundingClientRect(), pan=$("infoPanel");
  const xy=ll=>{const p=m.latLngToContainerPoint(ll);return [p.x+mapRect.left,p.y+mapRect.top];};
  const pathKey=pts=>JSON.stringify(pts.map(ll=>[ll.lat??ll[0],ll.lng??ll[1]].map(n=>Math.round(n*1e5))));
  const rings=Object.values(m._layers).filter(l=>l.options?.atlasFocusName && l.getElement?.()?.isConnected);
  const screenRings=ref.names.map((name,i)=>{
    const target=xy(ref.pins[i]);const candidates=rings.filter(l=>l.options.atlasFocusName===name).map(l=>{
      const el=l.getElement(), bb=el.getBBox(), c=new DOMPoint(bb.x+bb.width/2,bb.y+bb.height/2).matrixTransform(el.getScreenCTM());
    return [c.x,c.y,l.getRadius(),l.options.weight,l.options.atlasHitRadius??l.getRadius()];
    });
    return candidates.sort((a,b)=>Math.hypot(a[0]-target[0],a[1]-target[1])-Math.hypot(b[0]-target[0],b[1]-target[1]))[0]||null;
  });
  const tracks=Object.values(m._layers).filter(l=>l.options?.pane==="lineFocus" && l instanceof L.Polyline && l.getElement?.()?.isConnected);
  for(const l of tracks)l.getElement().setAttribute("data-qa-track","");
  return {at:performance.now()-window.__start,zoom:m.getZoom(),center:[m.getCenter().lat,m.getCenter().lng],panelHeight:pan.getBoundingClientRect().height,
    panelTop:pan.getBoundingClientRect().top,buttonVisible:!!$("lineStationSheet")?.getClientRects().length,
    trusted:window.__trusted,selected:current?.title,overview:current?.overview,sections:ref.edges.map(edge=>edge.map(xy)),
    labels:[...document.querySelectorAll(".leaflet-tooltip.station-label-focus")].filter(el=>el.getClientRects().length).map(el=>el.textContent),
    pins:ref.pins.map(xy),screenRings,focusPaths:tracks.length,
    geometryMatches:JSON.stringify((current?.parts||[]).map(pathKey).sort())===JSON.stringify(ref.edges.map(pathKey).sort())};
}
const mark=s=>({zoom:s.zoom,center:s.center,pins:s.pins,screenRings:s.screenRings,panelTop:s.panelTop,focusPaths:s.focusPaths});
function sameView(a,b){
  const close=(x,y,eps)=>Array.isArray(x)&&Array.isArray(y)&&x.length===y.length&&
    x.every((v,i)=>typeof v==="number"&&Math.abs(v-y[i])<=eps);
  return Math.abs(a.zoom-b.zoom)<1e-8&&close(a.center,b.center,1e-8)&&Math.abs(a.panelTop-b.panelTop)<=.1&&a.focusPaths===b.focusPaths&&
    a.pins.length===b.pins.length&&a.pins.every((p,i)=>close(p,b.pins[i],.1))&&
    a.screenRings.length===b.screenRings.length&&a.screenRings.every((p,i)=>close(p,b.screenRings[i],.1));
}
async function run(browser,width,id){
  const ref=JSON.parse(fs.readFileSync(path.join(refs,id,"reference.json")));
  const rc=await fetch(new URL("station-directory/overviews/"+ref.bucket,base));
  assert.equal(sha(Buffer.from(await rc.arrayBuffer())),ref.sha256);
  const row={id,width,title:ref.title,station:ref.station,names:ref.names,missing:ref.missingBaseSections,frames:[]};rows.push(row);
  const ctx=await browser.newContext({viewport:{width,height:width===390?844:900},deviceScaleFactor:1,locale:"zh-CN",serviceWorkers:"block"});
  try{
    await ctx.route("**/*",r=>new URL(r.request().url()).origin===base.origin?r.continue():r.abort());
    const p=await ctx.newPage();p.setDefaultTimeout(5500);row.pageErrors=[];
    p.on("pageerror",e=>row.pageErrors.push(e.message.slice(0,160)));
    await p.goto(base.href,{waitUntil:"domcontentloaded"});await p.waitForFunction(()=>typeof state!=="undefined"&&state.map?.getPane("lineFocus"));
    const menu=p.locator("#toggleWorkspace");if(await menu.getAttribute("aria-expanded")!=="true")await menu.click();
    await p.locator("[data-view=stations]").click();await p.locator("#stationSearch").fill(ref.station);
    await p.locator(`#directoryList [data-station="${ref.station}"]`).click();
    const group=p.locator("#infoContent [data-directory-group=lines]");if(!await group.evaluate(x=>x.open))await group.locator(":scope > summary").click();
    const line=group.locator("summary").filter({hasText:new RegExp("^"+ref.title+"\\s*·")});
    await line.evaluate(el=>el.addEventListener("pointerdown",e=>{window.__start=performance.now();window.__trusted=e.isTrusted;},{once:true}));
    await line.click();
    for(const [name,t] of [["five",3850],["twelve",12050]]){
      await p.evaluate(ms=>new Promise(ok=>setTimeout(ok,Math.max(0,window.__start+ms-performance.now()))),t);
      const before=await p.evaluate(inspect,ref), prefix=`${width}-${id}-${name}`;
      const actual=await p.screenshot({path:path.join(out,prefix+".png")});
      const saved=await p.evaluate(()=>performance.now()-window.__start);
      const control=await p.screenshot({style:"[data-qa-track]{visibility:hidden!important}",path:path.join(out,prefix+"-control.png")});
      const restored=await p.screenshot({path:path.join(out,prefix+"-restored.png")});
      const after=await p.evaluate(inspect,ref);
      row.frames.push({...before,name,saved,prefix,stable:sameView(before,after),afterMark:mark(after),hashes:[actual,control,restored].map(sha)});
    }
    if(mode==="candidate" && width===390){
      const button=p.locator("#lineStationSheet"), content=p.locator("#infoContent");
      assert.equal(await content.isVisible(),false);assert.equal(await button.getAttribute("aria-expanded"),"false");
      await button.click();await frame(p);assert.equal(await content.isVisible(),true);assert.equal(await button.getAttribute("aria-expanded"),"true");
      assert.equal(await line.evaluate(el=>el.parentElement.open),true);
      await button.click();await frame(p);assert.equal(await content.isVisible(),false);
      assert.equal(await p.evaluate(()=>LineFocus.active?.title),ref.title);
      if(id==="06"){
        const name="友好", pin=await p.evaluate(i=>{const layer=Object.values(state.map._layers).find(l=>l.options?.atlasFocusName===i);const el=layer.getElement(),b=el.getBBox();
          const q=new DOMPoint(b.x+b.width/2,b.y+b.height/2).matrixTransform(el.getScreenCTM());return [q.x,q.y];},name);
        await p.mouse.click(...pin);await p.waitForFunction(n=>document.querySelector("#infoTitle").textContent===n,name);
        row.pickedNeighbor=await p.locator("#infoTitle").textContent();assert.equal(await content.isVisible(),true);
      }
      await p.locator("#clearLineFocus").click();await frame(p);assert.equal(await content.isVisible(),true);assert.equal(await button.isVisible(),false);
      row.toggleRoundTrip=true;
    }
    if(mode==="candidate" && width===1440){assert.equal(await p.locator("#lineStationSheet").isVisible(),false);row.desktopUnchanged=true;}
    assert.equal(row.pageErrors.length,0);
  }catch(e){row.error=String(e.message).slice(0,400);}
  finally{await ctx.close();console.log(width,ref.title,row.frames.map(f=>[Math.round(f.saved),f.stable]),row.error||"");}
}
(async()=>{
  const b=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER||"/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
    headless:true,args:["--disable-sync","--no-proxy-server","--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"]});
  try{const widths=mode==="baseline"?[390]:[390,1440];
    for(const id of ids)await Promise.all(widths.map(w=>run(b,w,id)));
  }finally{fs.writeFileSync(path.join(out,"frames.json"),JSON.stringify({mode,version:b.version(),rows})+"\n",{flag:"wx"});await b.close();}
  if(rows.some(r=>r.error||r.frames.length!==2||r.frames.some(f=>!f.trusted||!f.geometryMatches||!f.stable||!f.focusPaths||f.selected!==r.title||f.name==="five"&&f.saved>5000)))process.exitCode=2;
})().catch(e=>{console.error(e);process.exitCode=1;});
