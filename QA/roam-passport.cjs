// node QA/roam-passport.cjs http://127.0.0.1:18773/ /path/to/evidence
const { chromium } = require("playwright-core");
const { strict: assert } = require("node:assert");
const path = require("node:path");
const [url, output] = process.argv.slice(2);
const records = Array.from({length:9},(_,i)=>({
  id: require("node:crypto").randomUUID(), status: i % 3 ? "travelled" : "needsReview",
  date: "2026-11-2"+i, departure:"08:30",train:["G21","D2281","K614"][i%3], source:"manual",
  from:["北京南","南京南","连云港东"][i%3], to:["上海虹桥","深圳北","南昌"][i%3], note:i===1?"周末旅行，靠窗座":"",
  ticket:{seatClass:"二等座", seat:"08F", coach:"02", fare:i===1 ? "" : "328.50", attribute:"全价票", basis:"", printedNumber:"A00000"+i}
}));
(async()=>{
 const b = await chromium.launch({executablePath:process.env.RAILWAY_BROWSER,headless:true});
 try {
 const page=await b.newPage({serviceWorkers:"block", viewport:{width:1440,height:900}});
 page.setDefaultTimeout(5000);
 const errors=[]; page.on("pageerror",e=>{console.error(e.stack);errors.push(e.message)});
 page.on("requestfailed",r=>{if (r.url().startsWith(url) && r.resourceType()==="script") console.error(r.url(),r.failure());});
 page.on("response",r=>{if (r.url().startsWith(url) && r.status()>=400) console.error("local response",r.status(),r.url());});
 await page.route("**/*", r=>r.request().url().startsWith(url) ? r.continue() : r.abort());
 await page.goto(url,{waitUntil:"domcontentloaded"});
 await page.evaluate(r=>{
   localStorage.setItem("railway-atlas-passport",JSON.stringify(r));
   localStorage.setItem("railway-atlas-passport-activity-v1",JSON.stringify(["simulated","browsed"].flatMap(kind=>r.map(j=>({...j,kind})))));
 },records);
 await page.reload({waitUntil:"domcontentloaded"});
 if (!await page.locator('[data-view="experiences"]').isVisible()) await page.click('#toggleWorkspace');
 await page.locator('[data-view="experiences"]').click();
 await page.locator("#passportList article").first().waitFor();
 for(const [width,height,expected] of [[1440,900,3],[1024,768,2],[390,844,1]]){
   await page.setViewportSize({width,height});
   if(!await page.locator("#passportShelves").isVisible()) await page.locator("#toggleWorkspace").click();
   await page.evaluate(()=>document.querySelector(".workspace-content").scrollTop=0);
   for (const kind of ["browsed","simulated","travelled"]) {
     await page.locator('[data-shelf="'+kind+'"]').click();
     const list=kind==="travelled"?"#passportList":"#passportActivityList";
     await page.locator(list+" article").first().waitFor();
     const result=await page.evaluate(sel=>{
       const el=document.querySelector(sel),box=el.firstElementChild.getBoundingClientRect(),wrap=el.closest(".workspace-content");
       return {columns:getComputedStyle(el).gridTemplateColumns.split(" ").length, top:Math.round(box.top), bottom:Math.round(box.bottom),overflow:wrap.scrollWidth-wrap.clientWidth, viewport:Math.round(wrap.getBoundingClientRect().bottom)};
     },list);
     console.log(width,kind,result);
     if(output) await page.locator(".left-rail").screenshot({path:path.join(output,kind+width+".png")});
     assert.equal(result.columns,expected); assert.ok(result.overflow<=1); assert.ok(result.bottom<Math.min(result.viewport,height));
   }
 }
 await page.setViewportSize({width:1440,height:900});
 await page.click('[data-mode=detailed]');
 assert.equal(await page.locator("#passportList .ride-number").count(),0);
 await page.locator(".ride-open").first().click();
 assert.equal(await page.locator(".ride-number").first().innerText(),"上票号 A000000");
 await page.keyboard.press("Escape");
 await page.click("[data-mode=ticket]");
 await page.waitForFunction(()=>document.querySelector(".stub-img")?.naturalWidth===1280);
 assert.ok(await page.locator(".stub-img").first().evaluate(i=>i.src.startsWith("data:image/png;")));
 assert.equal(await page.locator("#passportList .ride-line:visible").count(),0);
 if(output)await page.locator(".left-rail").screenshot({path:path.join(output,"stubs.png")});
 await page.locator(".ride-open").first().click();
 assert.equal(await page.locator(".passport-preview .ride-number").innerText(),"上票号 A000000");
 await page.click(".passport-preview > button");
 await page.click("[data-mode=detailed]");
 const form=page.locator("#journeyForm");
 await page.click("#journeyFormGroup summary");
 for (const [k,v] of Object.entries({date:"2026-12-02",train:"K88",from:"南昌",to:"九江",printedSerial:"00123004561128Z000001"}))
   await form.locator('[name="'+k+'"]').fill(v);
 await form.locator('[type=submit]').click();
 const read = () => page.evaluate(()=>JSON.parse(localStorage.getItem("railway-atlas-passport"))[0]);
 const original=await read();
 assert.equal(original.ticket.printedSerial,"00123004561128Z000001");
 for (const k of ["seatClass","seat","coach","attribute","fare","basis"]) assert.equal(original.ticket[k],"");
 assert.ok(!("printedNumber" in original.ticket));
 await page.reload({waitUntil:"domcontentloaded"});
 if (!await page.locator('[data-view="experiences"]').isVisible()) await page.click('#toggleWorkspace');
 await page.locator('[data-view="experiences"]').click();
 await page.fill("#passportQuery","Z000001");
 assert.equal(await page.locator("#passportList article").count(),1);
 await page.click(".edit-record-ticket");
 await page.fill('#passportLedgerRows input[data-key="printedSerial"]',"");
 await page.fill('#passportLedgerRows input[data-key="printedNumber"]',"Z000001");
 await page.click("#passportLedgerSave");
 assert.equal((await read()).ticket.printedNumber,"Z000001");
 assert.ok(!("printedSerial" in (await read()).ticket));
 assert.equal((await read()).id,original.id);
 await page.click("#journeyFormGroup summary");
 for (const [k,v] of Object.entries({date:"2026-12-02",train:"K88",from:"南昌",to:"九江",printedSerial:"00000000000000Z000001",note:"试验备注"}))
   await form.locator('[name="'+k+'"]').fill(v);
 await form.locator('[name=status]').selectOption("travelled");
 await form.locator('[type=submit]').click();
 const updated = await read();
 assert.equal(updated.status,"travelled");assert.equal(updated.note,"试验备注");
 assert.equal(updated.id,original.id);assert.equal(updated.ticket.printedNumber,"Z000001");
 assert.equal(updated.ticket.printedSerial,"00000000000000Z000001");
 assert.deepEqual(errors,[]);
 console.log("passport checks passed");
 }finally{await b.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
