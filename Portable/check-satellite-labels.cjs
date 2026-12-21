// Run with the same playwright-core / RAILWAY_BROWSER setup as check-web-panels.cjs.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {withBrowser} = require("./check-history-network.cjs");

// One z6 vector tile. CJK local names use the built-in glyph renderer, so this
// exercises MapLibre's actual text expressions without contacting a tile server.
function places() {
  const values = ["city","東京","东京","京都","広島","广岛","大阪",""];
  const bytes = n => n < 128 ? [n] : [(n & 127) | 128, ...bytes(n >> 7)];
  const field = (tag, data) => [tag,...bytes(data.length),...data];
  const text = s => [...Buffer.from(s)];
  const city = (y, tags) => field(18, [
    ...field(18,[0,0,...tags]),24,1,...field(34,[9,...bytes(4096),...bytes(y*2)])
  ]);
  return Buffer.from(field(26, [120,2,...field(10,text("place")),
    ...city(1100,[1,1,2,1,3,2]), ...city(1700,[1,3]), ...city(2300,[1,4,4,5]), ...city(2900,[1,6,2,7]),
    ...["class","name","name:zh","name:zh-Hans","name_zh"].flatMap(k=>field(26,text(k))),
    ...values.flatMap(v=>field(34,field(10,text(v)))),40,...bytes(4096)
  ]));
}

async function exercise({browser,url}) {
  const web = path.resolve(__dirname,"../Web/satellite-labels/styles.js");
  const mac = path.resolve(__dirname,"../Sources/RailwayAtlas/Resources/SatelliteLabels/styles.js");
  assert.equal(fs.readFileSync(web,"utf8"),fs.readFileSync(mac,"utf8"));
  const context = await browser.newContext({viewport:{width:1280,height:800},serviceWorkers:"block"});
  const errors = [], key = "railway-atlas-map-settings-v1";
  const headers = {"Access-Control-Allow-Origin":"*"};
  await context.route("**/*",route=>{
    const location = route.request().url();
    if (location.startsWith(url)) return route.continue();
    if (location==="https://tiles.openfreemap.org/planet")
      return route.fulfill({headers,json:{tiles:["https://tiles.openfreemap.org/test/{z}/{x}/{y}.pbf"],minzoom:6,maxzoom:6}});
    if (location==="https://tiles.openfreemap.org/test/6/38/20.pbf")
      return route.fulfill({headers,contentType:"application/octet-stream",body:places()});
    return route.fulfill({headers,status:204});
  });
  const page = await context.newPage();
  page.setDefaultTimeout(10000);
  page.on("pageerror",error=>errors.push(error.message));
  await page.addInitScript(key=>{
    if (localStorage.getItem(key)) return;
    localStorage.setItem(key,JSON.stringify({panelVisible:true,showsNationalMetroOverview:false}));
    localStorage.setItem("railway-atlas-web-layers",JSON.stringify({baseLayer:"esri-satellite",showRail:false,showMetro:false}));
    localStorage.setItem("railway-atlas-map-camera",JSON.stringify({lat:54.16,lng:36.5625,z:7}));
  },key);
  await page.goto(url);
  const control = page.getByRole("checkbox",{name:"优先显示中文地名"});
  const base = page.locator("#baseLayer");
  await base.waitFor();
  assert.ok(await control.isHidden());
  await base.selectOption("esri-hybrid");
  assert.equal(await control.isChecked(),false);
  async function labels(chinese) {
    const expected = chinese ? ["东京","京都","广岛","大阪"] : ["東京","京都","広島","大阪"];
    await page.waitForFunction(expected=>{
      const gl = state.satelliteLabels?._labelsMap;
      if (!gl?.isStyleLoaded() || !gl.areTilesLoaded()) return false;
      const labels = gl.queryRenderedFeatures().filter(f=>f.sourceLayer==="place").map(f=>f.layer.layout["text-field"].sections[0].text);
      return labels.length===expected.length && expected.every(text=>labels.includes(text));
    },expected);
  }
  await labels(false);
  await page.evaluate(()=>{window.originalImagery=state.baseLayers["esri-satellite"]._container;});
  await control.check(); await labels(true);
  const initial = await page.evaluate(()=>{
    const gl=state.satelliteLabels._labelsMap;
    window.initialLabelsMap=gl;
    return {center:gl.getCenter().toArray(),zoom:gl.getZoom(),layers:gl.getStyle().layers};
  });
  for(const scale of [1,1.25,1.8,.75,1]){
    await page.locator("#pref-satelliteLabelScale").evaluate((slider,value)=>{
      slider.value=value;slider.dispatchEvent(new Event("input"));slider.dispatchEvent(new Event("change"));
    },scale);
    await page.waitForFunction(factor=>{
      const gl=state.satelliteLabels._labelsMap;
      return gl.isStyleLoaded() && gl.getStyle().layers.some(l=>l.id.startsWith("atlas-country-") && l.layout["text-size"]===16*factor);
    },scale);
    await labels(true);
    const result=await page.evaluate(()=>{
      const gl=state.satelliteLabels._labelsMap;
      return {center:gl.getCenter().toArray(),zoom:gl.getZoom(),layers:gl.getStyle().layers,
        unchanged:gl===initialLabelsMap && originalImagery===state.baseLayers["esri-satellite"]._container};
    });
    assert.ok(result.unchanged);assert.deepEqual(result.center,initial.center);assert.equal(result.zoom,initial.zoom);
    const expected=structuredClone(initial.layers);
    for(const layer of expected.filter(l=>l.type==="symbol")){
      const size=layer.layout["text-size"];
      layer.layout["text-size"]=Array.isArray(size)?size.map((v,i)=>i>=4 && i%2===0?v*scale:v):size*scale;
    }
    assert.deepEqual(result.layers,expected);
    if(process.env.ATLAS_SCREEN_DIR && [1,1.25,1.8].includes(scale)) {
      await (await page.evaluateHandle(()=>state.satelliteLabels._labelsMap.getCanvas())).asElement().screenshot({path:path.join(process.env.ATLAS_SCREEN_DIR,"sat-"+scale+".png")});
    }
    console.log("satellite",scale,"stable camera, imagery and boundaries, text layers",expected.filter(l=>l.type==="symbol").length);
  }
  assert.ok(await page.evaluate(()=>originalImagery===state.baseLayers["esri-satellite"]._container));
  await control.uncheck(); await labels(false);
  await base.selectOption("hybrid"); await control.check(); await labels(true);
  await base.selectOption("satellite"); assert.ok(await control.isHidden());
  await base.selectOption("esri-hybrid"); await labels(true);
  await page.reload(); assert.ok(await control.isChecked()); await labels(true);
  await page.locator("#importMapSettings").setInputFiles({name:"native.json",mimeType:"application/json",
    buffer:Buffer.from(JSON.stringify({version:1,map:{prefersChineseSatelliteLabels:false}}))});
  await labels(false); assert.ok(!await control.isChecked());
  assert.deepEqual(errors,[]);
  await context.close();
  console.log("卫星地名原样、中文优先、缺失和空译名回退、两种影像、重载与原生设置导入通过。");
}
withBrowser(exercise).catch(error=>{console.error(error);process.exitCode=1;});
