const assert=require('node:assert/strict'), path=require('node:path'), fs=require('node:fs');
const {withBrowser}=require('../Portable/check-history-network.cjs');
const target=process.env.ATLAS_SCREEN_DIR;
withBrowser(async({browser,url})=>{
  const ctx=await browser.newContext({viewport:{width:1180,height:780},serviceWorkers:'block'});
  const p=await ctx.newPage(); p.setDefaultTimeout(16000);
  const errors=[];p.on('pageerror',e=>errors.push(e.message));
  p.on("console",m=>{if(m.type()==='error')console.log(m.text().slice(0,180))});
  let outage=false;
  const chunks=[];
  await p.route('**/*',r=>{
    if(r.request().url().includes('/frontiers/')){
      chunks.push(r.request().url().split('/').pop());
      if(outage)return r.abort();
    }
    const u=r.request().url();
    if(u.startsWith(url))return r.continue();
    if(u.startsWith("https://tiles.openfreemap.org/planet"))
      return r.fulfill({headers:{"Access-Control-Allow-Origin":"*"},json:{tiles:["https://tiles.openfreemap.org/empty/{z}/{x}/{y}.pbf"],minzoom:0,maxzoom:14}});
    if(u.startsWith("https://tiles.openfreemap.org/fonts/"))return r.continue();
    return r.fulfill({status:204,headers:{"Access-Control-Allow-Origin":"*"}});
  });
  await p.addInitScript(()=>{
    localStorage.setItem("railway-atlas-map-settings-v1",JSON.stringify({panelVisible:false,showsNationalMetroOverview:false,satelliteLabelScale:1.25}));
    localStorage.setItem("railway-atlas-web-layers",JSON.stringify({baseLayer:"esri-hybrid",showRail:false,showMetro:false}));
    localStorage.setItem("railway-atlas-map-camera",JSON.stringify({lat:32,lng:98,z:4}));
  });
  await p.goto(url,{waitUntil:'domcontentloaded'});
  await p.waitForFunction(()=>typeof state!=='undefined' && state.satelliteLabels?._labelsMap?.isStyleLoaded());
  await p.evaluate(()=>{window.gl=state.satelliteLabels._labelsMap;window.glErrors=[];gl.on("error",e=>glErrors.push(e.error.message.slice(0,110)))});
  for(const [site,lat,lng,zoom] of [['world',32,98,4],['manzhouli',49.6,117.38,12],['dandong',40.112,124.395,13],['shanghai',31.28,121.14,11],['oder',52.4,14.5,10],['basel',47.6,7.58,11],['world2',25,15,5]]) {
    await p.evaluate(([lat,lng,z])=>state.map.setView([lat,lng],z,{animate:false}),[lat,lng,zoom]);
    await p.waitForTimeout(650);
    await p.waitForFunction(z=>gl.isStyleLoaded() && Math.abs(gl.getZoom()-z+1)<.1 && gl.areTilesLoaded(),zoom);
    await p.waitForTimeout(300);
    const info=await p.evaluate(()=>{
      const visible=gl.queryRenderedFeatures();
      const names=visible.filter(f=>f.layer.type==='symbol');
      const marks=names.filter(f=>f.layer.id==='atlas-border-names');
      const pair=marks.map(f=>f.properties.caption).filter(Boolean);
      return {zoom:gl.getZoom(),nameCount:names.length,other:names.filter(f=>!f.layer.id.startsWith("atlas-country-")).length,
        source:(gl.getStyle().sources.frontier.data.features||[]).filter(f=>f.properties.caption).map(f=>f.properties.caption),
        pair,detail:visible.filter(f=>f.layer.id==="atlas-border-detail" || f.layer.id==="atlas-province-detail").length,errors:glErrors.slice(0,3)};
    });
    console.log(site,JSON.stringify(info));
    if(site==="world")assert.equal(chunks.length,0);
    if(site==="manzhouli")assert.deepEqual(chunks.map(c=>c.split("-").slice(0,2).join("-")),["52-24"]);
    if(site==="oder"){
      const bends=await p.evaluate(()=>gl.queryRenderedFeatures({layers:["atlas-border-names"]}).map(f=>f.properties.angle));
      assert.ok(Math.max(...bends)-Math.min(...bends)>2);
    }
    if(target)await p.screenshot({path:path.join(target,site+'.png')});
    if(zoom<=5){assert.ok(info.nameCount>0);assert.equal(info.other,0);assert.equal(info.detail,0);}
    else {assert.ok(info.detail>0);assert.ok(info.pair.length>=1 && info.pair.length<=4);}
    if(site==='manzhouli')assert.ok(info.pair.some(s=>s.includes("中国") && s.includes("俄罗斯") && s.includes("内蒙古")));
    if(site==='dandong')assert.ok(info.pair.some(s=>s.includes("辽宁") && s.includes("朝鲜")));
    if(site==='shanghai')assert.ok(info.pair.some(s=>s.includes("江苏") && s.includes("上海")));
    if(site==='oder')assert.ok(info.pair.some(s=>s.includes("德国") && s.includes("波兰")));
  }
  outage=true;
  await p.evaluate(()=>state.map.setView([32.542,-117.036],11,{animate:false}));
  await p.waitForFunction(()=>state.satelliteLabels._detailUnavailable);
  assert.ok(await p.evaluate(()=>!document.querySelector("#satelliteLabelWarning").hidden));
  outage=false;
  await p.evaluate(()=>window.dispatchEvent(new Event("online")));
  await p.waitForFunction(()=>!state.satelliteLabels._detailUnavailable &&
    gl.queryRenderedFeatures({layers:["atlas-border-names"]}).some(f=>f.properties.caption?.includes("墨西哥")));
  assert.ok(await p.evaluate(()=>document.querySelector("#satelliteLabelWarning").hidden));
  console.log("PASS same-camera reconnect, curved lettering, initial tile requests",chunks);
  assert.deepEqual(errors,[]);
  await ctx.close();
}).catch(e=>{console.error(e);process.exitCode=1});
