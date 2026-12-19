const assert = require("node:assert/strict");
const fs = require("node:fs");
const {withBrowser} = require("./check-history-network.cjs");

withBrowser(async ({browser,url}) => {
  const mobile = await browser.newContext({serviceWorkers:"block",viewport:{width:390,height:844},acceptDownloads:true});
  const page = await mobile.newPage();
  await page.route("**/*",r=>new URL(r.request().url()).origin===new URL(url).origin?r.continue():r.abort());
  await page.goto(url, {waitUntil:"domcontentloaded"});
  await page.waitForFunction(()=>typeof state!=="undefined" && state.routes.length);
  await page.evaluate(()=>{
    setWorkspaceView("experiences"); setExperiencePage("passport"); setWorkspaceOpen(true);
    const row={date:"2023-04-01",train:"G9999",from:"北京西",to:"石家庄",departure:"08:00",status:"travelled"};
    state.journeys=Array.from({length:206},(_,i)=>({...row,id:crypto.randomUUID(),
      ticket:i===1?null:{seat:i%2?"03A":"17B",coach:"09",seatClass:"二等座",fare:"0.5",attribute:"学生票",
                         ...(i===0?{printedNumber:"X000101",printedSerial:"10001002000401X000101"}:{})}}));
    state.postcards=[]; renderPassport();document.getElementById("passportSelectAll").click();
  });
  await page.locator("#passportSaveCards").click();
  await page.waitForFunction(()=>!passportCardJob,null,{timeout:120000});
  assert.equal(await page.locator("#passportCardProgress").textContent(),"已收藏 206 张。");
  const fields=await page.evaluate(()=>state.postcards.slice(0,3).map(x=>x.fields));
  assert.deepEqual(fields.map(x=>x.postcardTicketNo),["X000101","X000102","X000103"]);
  assert.equal(fields[0].postcardBottomNo,"10001002000401X000101");
  assert.notEqual(fields[1].postcardBottomNo,fields[0].postcardBottomNo);
  assert.equal(fields[1].postcardSeatOther,""); assert.equal(fields[1].postcardSeat,"__other");
  assert.equal(fields[0].postcardPrice,"0.5"); assert.equal(fields[1].postcardPrice,"");
  assert(fields[0].marks.includes("学"));assert(!fields[1].marks.includes("学"));
  await page.evaluate(()=>{state.passportSelected=new Set(state.journeys.slice(0,3).map(j=>j.id));renderPassport();});
  const [download] = await Promise.all([page.waitForEvent("download",{timeout:60000}),page.locator("#passportZipCards").click()]);
  const buf=fs.readFileSync(await download.path());
  assert.equal(buf.readUInt16LE(buf.length-12),3);
  assert.equal(await page.evaluate(()=>state.postcards.length),206);
  assert.equal(await page.locator("#postcardTicketNo").inputValue(),"R000000");
  await page.evaluate(()=>{renderPassport();document.getElementById("passportSelectAll").click();});
  await page.locator("#passportSaveCards").click(); await page.locator("#passportCancelCards").click();
  await page.waitForFunction(()=>!passportCardJob);
  assert.equal(await page.evaluate(()=>state.postcards.length),206);
  assert.equal(await page.locator("#passportCardProgress").textContent(),"已取消。");
  await mobile.close();
  console.log("PASS 390 pt · 206 selected · ticket numbers, seat isolation, attributes, direct ZIP and cancellation");
}).catch(e=>{console.error(e);process.exitCode=1;});
