const assert = require("node:assert/strict");
const {withBrowser} = require("./check-history-network.cjs");
const day = "2026-12-20";
const west = "成都西", east = "成都龙泉驿";
const stations = {[west]:[30.687915,103.977504],[east]:[30.597457,104.191493]};
const targets = {V8:20,V508:23,V546:43,V7:19,V506:21,V548:42};
withBrowser(async ({browser,url})=>{
  const page = await browser.newPage({viewport:{width:1440,height:900},serviceWorkers:"block"});
  page.setDefaultTimeout(15000);
  const errors=[];
  page.on("pageerror",e=>errors.push(e.message));
  await page.route("**/*",r=>new URL(r.request().url()).origin===new URL(url).origin?r.continue():r.abort());
  await page.goto(url,{waitUntil:"domcontentloaded"});
  await page.waitForFunction(()=>typeof state!=="undefined" && state.map && state.routes.length && atlasRailDirectory.trains.length>10000);
  for(const [name,coord] of Object.entries(stations)){
    const result=await page.evaluate(name=>{
      StationMapBoard.focus(name);
      StationMapBoard.refresh();
      const p=StationMapBoard.coordinate(name), labels=[];
      state.map.eachLayer(l=>{
        if(l instanceof L.CircleMarker && l.getTooltip() && l.getLatLng().distanceTo(p)<50)
          labels.push(l.getTooltip().getContent().textContent);
      });
      return {p,labels};
    },name);
    console.log(name,result);
    assert.deepEqual(result.p,coord);
    const xy=await page.evaluate(coord=>{
      const point=state.map.latLngToContainerPoint(coord);
      const rect=state.map.getContainer().getBoundingClientRect();
      return [point.x+rect.left,point.y+rect.top];
    },coord);
    await page.mouse.click(...xy);
    await page.waitForFunction(name=>state.selectedStation===name,name,{timeout:4000});
    console.log("Selected",name);
    if(process.env.ATLAS_CAPTURE) await page.screenshot({path:process.env.ATLAS_CAPTURE+"/"+name+".png"});
    assert.ok(result.labels.includes(name) && !result.labels.includes(name===west?east:west));
  }
  const coverage=await page.evaluate(async ({day,east})=>{
    const rows=atlasRailDirectory.trains.filter(([,c,s])=>atlasRailDirectory.calendars[c].includes(day.replaceAll("-","")) &&
      s.some(([i])=>atlasRailDirectory.names[i]===east));
    const results=[];
    for (const [train,,s,trip] of rows){
      const stops=s.map(([i])=>atlasRailDirectory.names[i]);
      const [from,to]=stops[0]===east?stops.slice(0,2):stops.slice(-2);
      const r=await RailPaths.find({train,trip,date:day,from,to});
      if(!r.geometryAvailable || r.trip!==trip || r.legs.length!==1) throw Error(train+" "+trip);
      const point=from===east?r.legs[0][0]:r.legs[0].at(-1);
      results.push(state.map.distance(point,StationMapBoard.coordinate(east)));
    }
    return {trips:results.length,maxOffsetMetres:Math.max(...results)};
  },{day,east});
  console.log(coverage);
  assert.equal(coverage.trips,32);
  assert.ok(coverage.maxOffsetMetres<120);
  const slices=await page.evaluate(async ({day,east,west})=>{
    const cases=[["V8",east,west],["V7",west,east],["V547",east,west],["V505",east,"蓬溪"]];
    const result=[];
    for(const [train,from,to] of cases){
      const r=await RailPaths.find({train,from,to,date:day});
      result.push([train,r.geometryAvailable,r.legs.length,r.stops.map(s=>s.name),r.trip]);
    }
    try {await RailPaths.find({train:"V508",from:east,to:west,date:day});}
    catch(e){return result;}
    throw Error("V508 should not stop at Chengdu West");
  },{day,east,west});
  console.log(slices);
  for(const [,ok,count] of slices){assert.ok(ok);assert.equal(count,1);}
  assert.equal(slices[2][4],"760000V54600");
  assert.equal(slices[3][4],"760000V50800");
  const open=async()=>{
    if(await page.getAttribute("#toggleWorkspace","aria-expanded")!=="true") await page.click("#toggleWorkspace");
  };
  await open();
  await page.click('[data-view="experiences"]');
  await page.click("#toggleJourney");
  for(const [number,count] of Object.entries(targets)){
    await open();
    await page.fill("#libraryDate",day);
    await page.fill("#libraryTrain",number);
    await page.locator("#libraryResults button").filter({hasText:new RegExp("^"+number+"\\b")}).first().click();
    await page.waitForFunction(t=>state.route?.geometryAvailable && RailLibrary.trainNames(state.route.train).includes(t),number);
    const route=await page.evaluate(()=>({stops:state.route.stops.map(s=>s.name),legs:state.route.legs}));
    assert.equal(route.legs.length,count);
    const reverse=route.stops.at(-1)===east;
    const leg=reverse?route.legs.at(-1).slice().reverse():route.legs[0];
    assert.equal(reverse?route.stops.at(-1):route.stops[0],east);
    assert.ok(Math.hypot(leg[0][0]-stations[east][0],leg[0][1]-stations[east][1])<0.001);
    const south=["V8","V546","V7","V548"].includes(number);
    assert.equal(route.stops.includes(west),south);
    assert.equal(Math.min(...leg.map(p=>p[0]))<30.49,south);
    console.log(number,count,route.stops.slice(0,2),leg.length);
    await page.click("#playJourney");
    await page.waitForFunction(()=>state.playbackMarker && state.map.distance(state.map.getCenter(),state.playbackMarker.getLatLng())<100);
    await page.click("#playJourney");
  }
  // Simulate the previous offline cache when an upgrade has no network.
  await page.evaluate(async()=>{
    const data=structuredClone(atlasRailDirectory);
    for(const [name,[old]] of Object.entries(atlasStationCorrections))
      data.coordinates[data.names.indexOf(name)]=old;
    await (await caches.open("railway-atlas-roam-v1")).put(new URL("data/roam/index.json",location.href),new Response(JSON.stringify(data)));
  });
  await page.route("**/data/roam/**",r=>r.abort());
  await page.reload({waitUntil:"domcontentloaded"});
  await page.waitForFunction(()=>typeof StationMapBoard!=="undefined" && atlasRailDirectory.trains.length>10000);
  assert.deepEqual(await page.evaluate(()=>StationMapBoard.coordinate("成都龙泉驿")),stations[east]);
  const remaining=await page.evaluate(()=>Object.entries(atlasStationCorrections).filter(([name,[,correct]])=>
    String(StationMapBoard.coordinate(name))!==String(correct)).map(([name])=>name));
  assert.deepEqual(remaining,[]);
  console.log("Legacy station coordinates restored with stream unavailable");
  assert.deepEqual(errors,[]);
}).catch(e=>{console.error(e);process.exitCode=1});
