const fs=require("node:fs"),path=require("node:path"),crypto=require("node:crypto");
const {chromium}=require("playwright-core");
const [web,out,mode]=process.argv.slice(2), origin="http://127.0.0.1:33217";
const sites=[["manzhouli",49.6292,117.342,14],["haidian",39.982,116.311,15],["paris",48.8738,2.295,15]];
const allowed=new Set("tiles.versatiles.org tiles.openfreemap.org server.arcgisonline.com basemaps.cartocdn.com gibs.earthdata.nasa.gov".split(" "));
const mime={".js":"application/javascript",".mjs":"application/javascript",".html":"text/html; charset=utf-8",".css":"text/css",".json":"application/json",".png":"image/png",".svg":"image/svg+xml",".wasm":"application/wasm"};
const report={started:new Date().toISOString(),mode,appSHA256:crypto.createHash("sha256").update(fs.readFileSync(path.join(web,"app.js"))).digest("hex"),sites:[]};
async function site(browser, spec){
  const [name,lat,lng,z]=spec, ctx=await browser.newContext({viewport:{width:1110,height:720},serviceWorkers:"block",locale:"zh-CN"});
  const row={name,lat,lng,z,steps:[],checks:{}};report.sites.push(row);
  try{
    await ctx.addInitScript(({lat,lng,z})=>{if(location.hostname==="127.0.0.1"){
      localStorage.setItem("railway-atlas-map-camera",JSON.stringify({lat,lng,z}));
      localStorage.setItem("railway-atlas-web-layers",JSON.stringify({baseLayer:"versatiles-vector",showRail:true}));
    }},{lat,lng,z});
    await ctx.route("**/*",async r=>{
      const u=new URL(r.request().url());
      if(u.origin!==origin)return allowed.has(u.hostname)?r.continue():r.abort();
      const f=path.resolve(web,"."+(u.pathname==="/"?"/index.html":decodeURIComponent(u.pathname)));
      if(!f.startsWith(web+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile())return r.fulfill({status:404,body:""});
      return r.fulfill({body:fs.readFileSync(f),contentType:mime[path.extname(f)]||"application/octet-stream"});
    });
    const p=await ctx.newPage(),hosts={};p.setDefaultTimeout(6000);
    row.jsErrors=[];p.on("pageerror",e=>row.jsErrors.push(String(e.stack||e.message).slice(0,600)));
    p.on("response",r=>{const u=new URL(r.url());if(allowed.has(u.hostname)){const k=u.hostname+":"+r.status();hosts[k]=(hosts[k]||0)+1;}});
    await p.goto(origin,{waitUntil:"domcontentloaded"});
    try{await p.waitForFunction(()=>document.querySelector("#journeyForm")?.elements.date.value && typeof state!=="undefined" && state.map);}
    catch(e){throw Error(e.message+" "+await p.locator("#appToast,#mapDataError").allTextContents()+" "+row.jsErrors.join(" "));}
    if(!await p.locator("button[data-view=layers]").isVisible())await p.locator("#toggleWorkspace").click();
    await p.locator("button[data-view=layers]").click();
    if(!await p.locator("#basemapPanel").evaluate(el=>el.open))await p.locator("#basemapPanel > summary").click();
    const snapshot=()=>{
      const m=state.map, base=state.baseLayers[document.querySelector("#baseLayer").value];
      const sub=base.getLayers?.()??[base], point=m.latLngToContainerPoint(m.getCenter());
      const raster=sub.filter(l=>l._url).map(l=>({host:new URL(l._url.replace("{s}","a")).host,loaded:[...l.getContainer().querySelectorAll("img")].filter(i=>i.complete&&i.naturalWidth>0).length}));
      const gl=sub.find(l=>l._labelsMap)?._labelsMap;
      let symbols=[],sourcesReady=false;
      if(gl?.getStyle()?.layers?.length){sourcesReady=gl.areTilesLoaded();symbols=gl.queryRenderedFeatures().filter(f=>f.layer.type==="symbol").map(f=>String(f.properties.name||"")).filter(Boolean);}
      const center=m.getCenter();
      return {id:document.querySelector("#baseLayer").value,raster,symbols:[...new Set(symbols)].slice(0,40),sourcesReady,
        hasOverlay:!!gl,geometry:[center.lat,center.lng,m.getZoom(),point.x,point.y],template:sub.find(l=>l._url)?._url||null,
        imageLayer:L.stamp(sub.find(l=>l._url)||sub[0]),activeCredits:document.querySelector("#activeMapCredits")?.textContent,
        railChecked:document.querySelector("#showRail").checked,railStations:(()=>{let n=0;RailMapLayers.eachVisibleStation(()=>n++);return n;})(),
        stack:sub.map(l=>[L.stamp(l),m.hasLayer(l)])};
    };
    const ids=["versatiles-vector","esri-satellite","esri-hybrid","esri-satellite","versatiles-vector"];
    if(name==="haidian")ids.push("satellite","hybrid","satellite");
    for(const [i,id] of ids.entries()){
      await p.locator("#baseLayer").selectOption(id);
      const expectedVector=mode!=="baseline"&&id.endsWith("hybrid");
      const until=Date.now()+(expectedVector?16000:id==="satellite"?12000:7000);
      let shot;
      do{
        await p.waitForTimeout(230);shot=await p.evaluate(snapshot);
        if(id.includes("vector")?await p.locator(".leaflet-vectorBasemap-pane .leaflet-tile-loaded").count()>0:
          shot.raster.length&&shot.raster.every(r=>r.loaded>0)&&(!expectedVector||(shot.hasOverlay&&shot.symbols.length)))break;
      }while(Date.now()<until);
      shot.paintWaitDone=new Date().toISOString();shot.credits=shot.activeCredits;delete shot.activeCredits;
      if(name==="manzhouli" && i<5){
        // Public VersaTiles z13/6766/2791, rail 664184070. Read actual transparent rail ink, not map layer membership.
        shot.borderInk=await p.evaluate(()=>{
          const m=state.map, pane=m.getPane("railDetail"), box=m.getContainer().getBoundingClientRect();
          const tiles=[...pane.querySelectorAll("canvas.leaflet-tile-loaded")].map(c=>[c,c.getBoundingClientRect()]);
          return Array.from({length:11},(_,i)=>{
            const f=i/10, pt=m.latLngToContainerPoint([49.630074487+(49.628163397-49.630074487)*f,117.339509726+(117.343318462-117.339509726)*f]);
            const x=pt.x+box.left,y=pt.y+box.top;
            return tiles.some(([c,r])=>{
              if(x<r.left||x>=r.right||y<r.top||y>=r.bottom)return false;
              const k=c.width/r.width,q=Math.ceil(2*k), pixels=c.getContext("2d").getImageData(Math.floor((x-r.left)*k)-q,Math.floor((y-r.top)*k)-q,2*q+1,2*q+1).data;
              return pixels.some((val,j)=>j%4===3&&val>100);
            });
          });
        });
      }
      const file=`${name}-${i}-${id}.png`;await p.screenshot({path:path.join(out,file),clip:{x:405,y:145,width:650,height:455}});
      shot.screenshot=file;row.steps.push(shot);
      if(i===2&&mode!=="baseline"&&shot.hasOverlay){
        const measure=()=>{const m=state.map, gl=state.baseLayers["esri-hybrid"].getLayers().find(l=>l._labelsMap)._labelsMap,g=gl.getContainer().getBoundingClientRect(),b=m.getContainer().getBoundingClientRect(),c=m.getCenter();
          return [[c.lat,c.lng],[c.lat+.001,c.lng+.002],[c.lat-.001,c.lng-.003]].map(([lat,lng])=>{const a=gl.project([lng,lat]),d=m.latLngToContainerPoint([lat,lng]);return Math.hypot(g.left+a.x-b.left-d.x,g.top+a.y-b.top-d.y);});};
        const start=await p.evaluate(()=>{const c=state.map.getCenter();return [c.lat,c.lng,state.map.getZoom()];});
        await p.mouse.move(790,330);await p.mouse.down();await p.mouse.move(849,360,{steps:10});await p.mouse.up();
        await p.waitForTimeout(650);row.afterPan=await p.evaluate(measure);
        row.panDistance=await p.evaluate(([lat,lng])=>state.map.distance(state.map.getCenter(),[lat,lng]),start);
        row.checks.labelsAlignAfterRealDrag=row.panDistance>50&&Math.max(...row.afterPan)<1.5;
        await p.evaluate(([a,b,z])=>{state.map.setView([a,b],z,{animate:false});},start);
      }
    }
    row.checks.cameraStable=row.steps.every(s=>s.geometry.every((v,i)=>Math.abs(v-row.steps[0].geometry[i])<1e-6));
    row.checks.pureHasNoBaseLabels=[row.steps[1],row.steps[3]].every(s=>!s.hasOverlay&&s.raster.length===1&&s.raster[0].loaded>0);
    row.checks.sameEsriImagery=row.steps[1].imageLayer===row.steps[2].imageLayer&&row.steps[2].imageLayer===row.steps[3].imageLayer;
    row.checks.hybridHasVectorText=row.steps[2].hasOverlay&&row.steps[2].symbols.length>0;
    row.checks.railSwitchStayedOn=row.steps.every(s=>s.railChecked);row.hosts=hosts;
    if(name==="haidian"){
      row.checks.nasaPureAndBack=[row.steps[5],row.steps[7]].every(s=>!s.hasOverlay&&s.raster.length===1&&s.raster[0].loaded>0);
      row.checks.nasaRestoresSameImagery=row.steps[5].imageLayer===row.steps[6].imageLayer&&row.steps[6].imageLayer===row.steps[7].imageLayer;
      row.checks.nasaVectorText=row.steps[6].hasOverlay&&row.steps[6].symbols.length>0;
    }
  }catch(e){row.error=e.message;}finally{await ctx.close();console.log(name,row.error||JSON.stringify(row.checks));}
}
(async()=>{
  fs.mkdirSync(out,{recursive:false});
  const macEdge="/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge";
  const b=await chromium.launch({headless:true,executablePath:process.env.RAILWAY_BROWSER||(fs.existsSync(macEdge)?macEdge:undefined),args:["--enable-unsafe-swiftshader"]});
  report.browser=b.version();
  const named=process.argv.slice(5), selected=named.length?sites.filter(s=>named.includes(s[0])):mode==="diagnostic"?sites.slice(0,1):sites;
  try{if(!selected.length)throw Error("no matching test site");await Promise.all(selected.map(s=>site(b,s)));}finally{await b.close();report.ended=new Date().toISOString();fs.writeFileSync(path.join(out,"result.json"),JSON.stringify(report,null,2)+"\n",{flag:"wx"});}
  if(report.sites.some(s=>s.error||Object.values(s.checks).some(v=>!v)))process.exitCode=1;
})().catch(e=>{console.error(e);process.exitCode=2;});
