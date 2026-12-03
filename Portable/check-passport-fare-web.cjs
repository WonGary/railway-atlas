const {withBrowser} = require("./check-history-network.cjs");
const assert = require("node:assert/strict");
const fs = require("node:fs/promises");

withBrowser(async ({browser, url}) => {
  const ctx = await browser.newContext({serviceWorkers:"block", viewport:{width:1200,height:850}});
  try {
    const page = await ctx.newPage(), errors = [];
    page.on("pageerror", error => errors.push(error.message));
    await page.route("**/*", route => new URL(route.request().url()).origin === new URL(url).origin ? route.continue() : route.abort());
    const base = {date:"2025-01-18",train:"G123",from:"甲东",to:"乙南",departure:"10:00",status:"travelled",source:"import",note:"虚构票"};
    const ticket = {seatClass:"硬卧代硬座",coach:"03",seat:"017a",attribute:"学生票",fare:"88.50",basis:"乘车收入 ÷ 5",passengerOwner:"本人"};
    const mine = {...base,id:"00000000-0000-4000-8000-000000000001",ticket};
    const redemption = {...base,id:"00000000-0000-4000-8000-000000000002",ticket:{...ticket,passengerOwner:undefined,seat:"017b",fare:"",basis:"兑换支出绝对值 ÷ 100"}};
    await page.addInitScript(seed => {
      if (!localStorage.getItem("railway-atlas-passport")) localStorage.setItem("railway-atlas-passport", JSON.stringify(seed));
    }, [mine,redemption]);
    const open = async () => {
      await page.goto(url, {waitUntil:"domcontentloaded"});
      await page.evaluate(() => { setWorkspaceOpen(true); setWorkspaceView("experiences"); setExperiencePage("passport"); });
    };
    const rows = () => page.evaluate(() => JSON.parse(localStorage.getItem("railway-atlas-passport")));
    const record = text => page.locator("#passportList .journey-record").filter({hasText:text});
    const fare = page.locator("#passportFareForm [name=fare]"), save = page.locator("#passportFareForm [type=submit]");
    const edit = async text => record(text).locator(".edit-journey-fare").click();
    const change = async (text, value) => { await edit(text); await fare.fill(value); await save.click(); };
    await open();
    await page.locator("#passportMissingFare").check();
    await page.locator("#passportSelectAll").click();
    assert.equal(await page.locator("#passportSelectionStatus").textContent(),"已选 1 条");
    await page.locator("#passportLedgerOpen").click();
    assert.equal(await page.locator("#passportLedgerRows fieldset").count(),1);
    await page.locator("#passportLedgerCancel").click();
    await page.locator("#passportClearSelection").click();
    await page.locator("#passportMissingFare").uncheck();
    await page.locator("#passportLedgerOpen").click();
    const prices=page.locator("#passportLedgerRows [data-key=fare]");
    await prices.nth(0).fill("125.5"); await prices.nth(1).fill("0");
    await page.locator("#passportLedgerSave").click();
    assert.deepEqual((await rows()).map(r=>r.ticket.fare),["125.5","0"]);
    await page.reload({waitUntil:"domcontentloaded"});
    assert.deepEqual((await rows()).map(r=>r.ticket.fare),["125.5","0"]);
    await page.evaluate(seed=>localStorage.setItem("railway-atlas-passport",JSON.stringify(seed)),[mine,redemption]);
    await open();
    await page.locator("#journeyFormGroup > summary").click(); // 手填表单收在“记一程”里
    const form = page.locator("#journeyForm"), field = name => form.locator(`[name=${name}]`);
    for (const [name,value] of Object.entries({date:"2025-03-03",train:"D321",from:"丙东",to:"丁南",fare:"098.50"}))
      await field(name).fill(value);
    await form.locator("[type=submit]").click();
    assert.equal((await rows())[0].ticket.fare,"98.5");
    assert.equal((await rows())[0].ticket.fareSource,"手填");
    await page.locator("#passportMissingFare").check();
    assert.equal(await page.locator("#passportList .journey-record").count(),1);
    await change("017b","0");
    assert.equal(await page.locator("#passportList .journey-record").count(),0);
    await page.locator("#passportMissingFare").uncheck();
    let saved = await rows(), other = saved.find(r=>r.id===redemption.id);
    assert.equal(other.ticket.fare,"0"); assert.equal(other.ticket.basis,redemption.ticket.basis);
    assert.ok((await record("017b").locator(".passenger-owner").inputValue())==="待核对");
    assert.deepEqual(saved.find(r=>r.id===mine.id),mine);
    await edit("017a"); assert.equal(await fare.inputValue(),"88.50");
    await fare.fill("88.5"); await save.click();
    assert.deepEqual((await rows()).find(r=>r.id===mine.id),mine);
    await edit("017a"); await fare.fill("300"); await page.locator("#cancelPassportFare").click();
    assert.deepEqual((await rows()).find(r=>r.id===mine.id),mine);
    await edit("017a"); await fare.fill("-3"); await save.click();
    assert.equal(await fare.evaluate(el=>el.validity.valid),false);
    assert.deepEqual((await rows()).find(r=>r.id===mine.id),mine);
    await fare.fill("９０．０５"); await save.click();
    await open();
    await edit("017a"); assert.equal(await fare.inputValue(),"90.05"); await page.locator("#cancelPassportFare").click();
    await change("D321","");
    const before = await rows(), manual = before.find(r=>r.train==="D321");
    const csv = "date,train,from,to,departure,席别,车厢号,座位号,车票属性,票价（元）,计价依据\n2025-03-03,D321,丙东,丁南,,,,,,18.5,积分推算";
    await page.locator("#importPassport").setInputFiles({name:"synthetic.csv",mimeType:"text/csv",buffer:Buffer.from(csv)});
    await page.waitForFunction(()=>document.getElementById("appToast").textContent.includes("没有可写入"));
    assert.deepEqual(await rows(),before);
    async function exported(button) {
      const downloading = page.waitForEvent("download");
      await page.locator(button).click();
      return fs.readFile(await (await downloading).path(),"utf8");
    }
    await page.locator("#passportDataGroup > summary").click(); // 导出按钮收在“备份与导入”里
    const csvBody = await exported("#exportPassportCSV"), jsonBody = await exported("#exportPassport");
    const csvRows = await page.evaluate(text=>parseCSV(text), csvBody);
    assert.ok(csvRows.some(r=>r.train==="D321" && r["票价（元）"]==="" && r["票价录入方式"]==="手填"));
    assert.ok(csvRows.some(r=>r["座位号"]==="017a" && r["票价（元）"]==="90.05" && r["计价依据"]===ticket.basis));
    assert.deepEqual(JSON.parse(jsonBody).journeys, before);
    assert.deepEqual(manual.ticket,{seatClass:"",coach:"",seat:"",attribute:"",basis:"",fare:"",fareSource:"手填"});
    // Simulate a second tab changing the price after the editor opened.
    await edit("017a");
    await page.evaluate(id=>{
      const list = JSON.parse(localStorage.getItem(STORAGE.passport));
      list.find(r=>r.id===id).ticket.fare="60"; localStorage.setItem(STORAGE.passport,JSON.stringify(list));
    },mine.id);
    await fare.fill("45"); await save.click();
    assert.equal((await rows()).find(r=>r.id===mine.id).ticket.fare,"60");
    assert.deepEqual(errors,[]);
    console.log("PASS：网页新增、按缺价筛选、同程选票、取消/非法输入、旧依据、零元、清空、重载、重复导入、CSV 和跨页签冲突。");
  } finally { await ctx.close(); }
}).catch(error=>{console.error(error);process.exitCode=1;});
