const assert = require("node:assert/strict");
const {withBrowser} = require("./check-history-network.cjs");

withBrowser(async ({browser,url}) => {
  const page = await browser.newPage({viewport:{width:1440,height:920},serviceWorkers:"block"});
  const errors=[];
  page.on("pageerror",e=>errors.push(e.message));
  await page.route("**/*",r=>new URL(r.request().url()).origin===new URL(url).origin ? r.continue() : r.abort());
  await page.goto(url,{waitUntil:"domcontentloaded"});
  await page.waitForFunction(()=>typeof state!=="undefined" && state.map && state.corridor);
  await page.evaluate(()=>{
    setWorkspaceOpen(false);
    $("infoPanel").hidden=true;
    state.map.setView(StationMapBoard.coordinate("庆阳"),12,{animate:false});
  });
  const target = await page.waitForFunction(()=>{
    const map=state.map, bounds=map.getContainer().getBoundingClientRect();
    for(const tile of map.getContainer().querySelectorAll("canvas.leaflet-tile")) {
      const rect=tile.getBoundingClientRect();
      for (const hit of tile.hits || []) {
        if(hit.tags?.name!=="银西高速线" || Number(hit.tags.maxspeed)!==250) continue;
        for(let i=1;i<hit.points.length;i++) {
          const a=hit.points[i-1],b=hit.points[i];
          const x=rect.left+(a[0]+b[0])/2*rect.width/256, y=rect.top+(a[1]+b[1])/2*rect.height/256;
          if (x<bounds.left+140 || x>bounds.right-150 || y<bounds.top+130 || y>bounds.bottom-85) continue;
          if(document.elementFromPoint(x,y)?.closest("#map") && Math.hypot(b[0]-a[0],b[1]-a[1])>8)
            return [x,y];
        }
      }
    }
  },null,{timeout:15000});
  await page.mouse.click(...await target.jsonValue());
  await page.waitForFunction(()=>LineFocus.active?.backing?.length && $("infoContent").querySelectorAll(".rail-sequence li").length===17);
  const summary=await page.evaluate(()=>{
    const focus=LineFocus.active;
    const paths=focus.backing, rows=[...document.querySelectorAll("#infoContent .rail-sequence li")].map(el=>el.textContent);
    const joins=paths.slice(1).map((p,i)=>L.latLng(paths[i].at(-1)).distanceTo(p[0]));
    window.testSelectedLine=focus;
    return {title:focus.title,first:rows[0],last:rows.at(-1),paths:paths.length,located:focus.stops.length,
      maxGap:Math.max(...joins),color:focus.backingStyle().color};
  });
  assert.deepEqual(summary,{title:"银西高速线",first:"西安北 0 km",last:"吴忠 543 km",paths:13,located:14,maxGap:0,color:"#b58b00"});
  await page.evaluate(()=>{
    state.map.setView(StationMapBoard.coordinate("庆城"),10,{animate:false});
    state.map.panBy([56,34],{animate:false});
    state.map.setZoom(11,{animate:false});
    LineFocus.refresh();
  });
  assert.equal(await page.evaluate(()=>LineFocus.active===window.testSelectedLine && LineFocus.active.backing.length===13 &&
    state.map.getPane("lineFocus").querySelector('path[stroke="#b58b00"]')!==null),true);
  if(process.env.ATLAS_LINE_SCREENSHOT) await page.screenshot({path:process.env.ATLAS_LINE_SCREENSHOT});
  await page.locator("#infoContent .rail-sequence button").getByText("庆城",{exact:true}).or(
    page.getByRole("button",{name:"庆城",exact:true}).first()).first().click();
  await page.waitForFunction(()=>$("infoTitle").textContent==="庆城" && document.querySelector('[data-station-directory="庆城"]'));
  assert.deepEqual(errors,[]);
  console.log(JSON.stringify(summary),"庆城站表 PASS");
}).catch(e=>{console.error(e);process.exitCode=1;});
