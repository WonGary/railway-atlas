const assert=require('node:assert/strict');
const {withBrowser}=require('../Portable/check-history-network.cjs');
withBrowser(async({browser,url})=>{
 const page=await browser.newPage({viewport:{width:1280,height:780},serviceWorkers:"block"});
 const errors=[];
 page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',r=>r.request().url().startsWith(url)?r.continue():r.abort());
 await page.goto(url,{waitUntil:"domcontentloaded"});
 await page.waitForFunction(()=>typeof state!=="undefined" && state.map?._loaded && document.querySelector(".size-compact"));
 await page.evaluate(()=>{
    setWorkspaceOpen(true);setWorkspaceView("settings");document.querySelector(".size-compact").click();
    state.map.setView([0,-150],10,{animate:false});
    for(const [i,props] of [{},{transit:true},{selected:()=>true},{focused:true}].entries()){
      const marker=L.circleMarker([0,-150],{radius:4});
      marker.setLatLng(state.map.containerPointToLatLng([520,125+i*120]));
      StationLabels.bind(marker,"测试站"+i,{minZoom:0,...props});marker.addTo(state.map);
    }
 });
 const measure=async()=>page.evaluate(()=>[0,1,2,3].map(i=>{
   const e=[...document.querySelectorAll(".station-label")].find(t=>t.textContent==="测试站"+i);
   return e&&parseFloat(getComputedStyle(e).fontSize);
 }));
 await page.waitForFunction(()=>document.querySelectorAll('.station-label').length>=4);
 const test=async expected=>{
   const result=await measure();
   console.log("actual px",result);
   for(let i=0;i<4;i++)assert.ok(Math.abs(result[i]-expected[i])<.02);
 };
 await test([16.25,14.375,18.9,18.9]);
 for(const [field,value] of [['stationLabelScale',2],['highlightLabelScale',.75],['platformLabelScale',1.4]]){
   await page.locator('#pref-'+field).evaluate((el,v)=>{el.value=v;el.dispatchEvent(new Event('change'))},value);
 }
 await page.waitForTimeout(250);await test([25,14.375,10.5,10.5]);
 assert.equal(await page.evaluate(()=>getComputedStyle(document.documentElement).getPropertyValue("--platform-scale")), "1.4");
 assert.deepEqual(errors,[]);
 console.log("PASS railway/metro/selected/focused, independent switching and platform scale");
 await page.close();
}).catch(e=>{console.error(e);process.exitCode=1});
