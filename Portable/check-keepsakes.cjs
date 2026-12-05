// Verify the dated interval survives a printed card, shared link and local passport.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const {withBrowser} = require("./check-history-network.cjs");

async function check({browser,devices,url}, phone, folder) {
  const context = await browser.newContext({...phone ? devices["Pixel 7"] : {viewport:{width:1430,height:950}},
    serviceWorkers:"block",acceptDownloads:true,locale:"zh-CN"});
  try {
    const page = await context.newPage(), failures=[];
    page.on("pageerror",error=>failures.push(error.message));
    await page.route("**/*",route=>new URL(route.request().url()).origin === new URL(url).origin ? route.continue() : route.abort());
    const hash = new URLSearchParams({ride:"1",train:"D174",day:"2026-11-26",from:"陇南",to:"广元"});
    await page.goto(url+"#"+hash,{waitUntil:"domcontentloaded"});
    await page.waitForFunction(()=>state.route?.stops.map(s=>s.name).join("/") === "陇南/广元");
    async function panel() {
      if (await page.locator("#toggleWorkspace").getAttribute("aria-expanded") !== "true")
        await page.locator("#toggleWorkspace").click();
    }
    await panel();
    await page.locator("#recordRidden").click();
    await page.locator('#journeyForm [name="note"]').fill("仅本机的合成测试备注");
    await page.locator('#journeyForm [type="submit"]').click();
    await page.locator("#footprintPanel summary").click();
    await page.waitForFunction(()=>document.getElementById("footprintStats").textContent.includes("最长"));
    assert.match(await page.locator("#footprintStats").textContent(),/1 条记录.*2 座经停车站/);
    assert.match(await page.locator("#footprintStamps").textContent(),/乘坐章 · 陇南/);
    await page.locator("#footprintKind").selectOption("simulated");
    assert.match(await page.locator("#footprintStats").textContent(),/0 条记录/);
    await page.locator("#passportList .postcard-from-record").click();
    await page.evaluate(()=>{document.querySelectorAll('[data-experience-page="postcard"] details.field-group[data-group]').forEach(d=>{d.open=true;});});
    await page.waitForFunction(()=>cardRoute?.geometryAvailable);
    await page.waitForFunction(()=>{
      const f=id=>document.getElementById(id).value, ride=["postcardFrom","postcardTo","postcardDate","postcardTrain"].map(f).join("|");
      return f("paperStationPrefix")==="45231" && f("paperPrintStation")==="陇南" &&
        f("postcardBottomNo")==="45231"+TicketSaleCode.generate(ride)+f("postcardDate").slice(5).replace("-","")+"R000000";
    });
    assert.match(await page.locator("#paperMiddleCode").inputValue(),/^(0\d|1\d|3\d)(00[1-9]|0[1-9]\d|1\d\d|200)$/);
    await page.locator("#postcardStyle").selectOption("stock-receipt");
    const read = id => page.locator("#"+id).inputValue();
    const usage = page.getByLabel("票面用语", {exact:true});
    const custom = page.getByLabel("自定义用语", {exact:true});
    const usageFromQR = () => page.evaluate(() =>
      RailwayTicketFace.ticketText(cardRoute).split("\n").find(line => line.startsWith("票面用语：")));
    assert.equal(await usage.inputValue(), "仅供报销使用");
    assert.equal(await usageFromQR(), "票面用语：仅供报销使用");
    await usage.selectOption({label:"自定义"});
    assert.equal(await usageFromQR(), undefined);
    await custom.fill("陇南出发，广元留念");
    await usage.selectOption({label:"限乘当日当次车"});
    assert.equal(await usageFromQR(), "票面用语：限乘当日当次车");
    assert.equal(await custom.isVisible(), false);
    await page.locator("#postcardStyle").selectOption("stock-blue");
    assert.equal(await usage.isVisible(), true);
    assert.equal(await usageFromQR(),"票面用语：限乘当日当次车");
    await page.locator("#postcardStyle").selectOption("stock-receipt");
    await usage.selectOption({label:"自定义"});
    assert.equal(await custom.inputValue(), "陇南出发，广元留念");
    await page.locator("#postcardSeat").selectOption("03F");
    await page.locator("#postcardPassenger").fill("保留旅客");
    await page.locator("#randomTicketNumbers").click();
    const serial = await read("postcardTicketNo");
    assert.match(serial,/^R\d{6}$/);
    assert.equal(await read("postcardPassenger"),"保留旅客");
    await page.locator("#randomTicketIdentity").click();
    assert.equal(await read("postcardTicketNo"),serial);
    assert.equal(await read("postcardSeat"),"03F");
    assert.equal((await read("postcardBottomNo")).slice(-7),serial.slice(-7));
    assert.deepEqual(await Promise.all(["postcardTrain","postcardFrom","postcardTo"].map(read)),["D174","陇南","广元"]);
    await page.locator("#postcardSeatClass").selectOption("硬卧");
    await page.locator("#postcardSeat").selectOption("03下铺");
    await page.locator("#linkTicketNumbers").uncheck();
    await page.locator("#postcardBottomNo").fill("ATLAS-971X123456");
    await page.locator("#linkTicketNumbers").check();
    await page.locator("#postcardTicketNo").fill("A000007");
    await page.evaluate(()=>{document.querySelector(".serial-parts").open=true;});
    await page.locator("#paperMiddleCode").fill("00010");
    await page.locator("#paperUseOrigin").click();
    await page.waitForFunction(() => document.getElementById("paperStationPrefix").value==="45231");
    await page.locator("#paperIssueDate").fill("2026-10-15");
    assert.equal(await read("postcardBottomNo"),"45231000101015A000007");
    await page.locator("#postcardPassenger").fill("测试旅客");
    for (const [id,value] of Object.entries({postcardIdNo:"RA99123456780027",postcardGate:"7、8",postcardMark:"",
      postcardIssuer:"陇南 · 收藏",postcardPrice:"68.50",postcardNotice:"陇南至广元",postcardNotice2:"留作旅途纪念"}))
      await page.locator("#"+id).fill(value);
    await page.locator('#postcardMarks input[value="学"]').check();
    await page.locator('#postcardMarks input[value="惠"]').check();
    assert.equal(await page.evaluate(()=>RailwayTicketFace.readData(cardRoute).idNoDisplay),"RA991234567800**");
    const ticketText = await page.evaluate(() => RailwayTicketFace.ticketText(cardRoute));
    assert.match(ticketText, /^票面用语：陇南出发，广元留念$/m);
    assert.match(ticketText,/标记：学惠/);
    assert.match(ticketText,/席位：003号下铺/);
    assert.match(ticketText,/下票号：45231000101015A000007/);
    assert.match(ticketText,/下票号：.*[A-Z0-9]{7}$/m);
    assert.match(ticketText,/https:\/\/wongary\.github\.io\/railway-atlas/);
    assert.ok(!ticketText.includes("RA99123456780027"));
    await page.locator("#cardOutput summary").click();
    await page.locator("#createRideShare").click();
    await page.locator("#rideShareLink").waitFor({state:"visible",timeout:8000}).catch(async e=>{
      throw Error(e.message+" "+await page.locator("#cardExportStatus").textContent());
    });
    const link = new URL(await page.locator("#rideShareLink").getAttribute("href"));
    const publicData = new URLSearchParams(link.hash.slice(1));
    assert.equal(publicData.get("from"),"陇南");
    assert.equal(publicData.get("to"),"广元");
    assert.equal(publicData.get("day"),"2026-11-26");
    assert.equal(publicData.get("trip"),"880000D17403");
    assert.deepEqual(Array.from(publicData.keys()).sort(),["day","depart","from","ride","to","train","trip"]);
    assert.ok(!decodeURIComponent(link.href).includes("测试"));
    if (!phone) {
      async function save(button, name) {
        try {
          const [download] = await Promise.all([page.waitForEvent("download",{timeout:10000}), button.click({timeout:9000})]);
          await download.saveAs(path.join(folder,name));
        } catch(error) {
          throw Error(`${name}: ${error.message}; ${failures.join("; ")}; ${await page.locator("#postcardStatus").textContent()}`);
        }
      }
      assert.equal(await page.locator("#printRideQR").isChecked(),false);
      fs.writeFileSync(path.join(folder,"ticket-text.txt"),ticketText);
      fs.writeFileSync(path.join(folder,"postcard-delivery.txt"),"PASS\n"+link.href+"\n");
      await save(page.locator("#downloadPostcard"),"receipt.png");
      for (const [format,name] of [["ticket","ticket.pdf"],["a4","sheet.pdf"],["svg","card.svg"],["wallpaper","wallpaper.png"]]) {
        await page.locator("#cardExportFormat").selectOption(format);
        await save(page.locator("#exportCardFormat"),name);
      }
      await page.locator("#postcardStyle").selectOption("stock-blue");
      await save(page.locator("#downloadPostcard"),"blue.png");
      await page.locator("#postcardStyle").selectOption("stock-red");
      await save(page.locator("#downloadPostcard"),"red.png");
      await page.locator("#printRideQR").check();
      await save(page.locator("#saveRideShare"),"share.png");
      await save(page.locator("#downloadPostcard"),"share-receipt.png");
      await page.locator("#cardExportFormat").selectOption("ticket");
      await save(page.locator("#exportCardFormat"),"share-ticket.pdf");
    }
    const recipient = await browser.newContext({serviceWorkers:"block"});
    try {
      const view = await recipient.newPage();
      await view.goto(url+link.hash,{waitUntil:"domcontentloaded"});
      await view.waitForFunction(()=>state.route?.stops.map(s=>s.name).join("/") === "陇南/广元");
      const incoming = await view.evaluate(()=>({trip:state.route.trip,rides:state.journeys.length,legs:state.route.legs.length}));
      assert.deepEqual(incoming,{trip:"880000D17403",rides:0,legs:1});
      await view.goto(url+"#"+new URLSearchParams({atlas:"line",name:"北同蒲线"}));
      await view.waitForFunction(()=>document.querySelector("#infoTitle").textContent==="北同蒲线" && LineFocus.active?.parts.length);
      await view.locator("#infoContent .rail-sequence button").filter({hasText:/^忻州$/}).click();
      await view.getByRole("button",{name:"复制本站链接"}).waitFor();
      await view.goto(url+"#"+new URLSearchParams({atlas:"station",name:"陇南"}));
      await view.waitForFunction(()=>document.querySelector("#infoTitle").textContent==="陇南");
      if (!phone) {
        // A fresh session also verifies that manual tickets do not depend on a previous ride.
        await view.evaluate(()=>{setWorkspaceView("experiences");setWorkspaceOpen(true);setExperiencePage("postcard");document.querySelectorAll('[data-experience-page="postcard"] details.field-group[data-group]').forEach(d=>{d.open=true;});});
        await view.locator("#postcardStyle").selectOption("stock-receipt");
        for (const [field,value] of Object.entries({From:"陇南",To:"广元",Date:"2026-11-26",Train:"OLD123"}))
          await view.locator("#postcard"+field).fill(value);
        await view.waitForFunction(()=>!cardRoute && !$("downloadPostcard").disabled && $("postcardStatus").textContent.includes("OLD123"));
        const [file]=await Promise.all([view.waitForEvent("download"),view.locator("#downloadPostcard").click()]);
        await file.saveAs(path.join(folder,"handwritten.png"));
        assert.ok(await view.locator("#rideShareResult").isHidden());
      }
    } finally { await recipient.close(); }
    assert.deepEqual(failures,[]);
    console.log(`${phone?"手机":"桌面"}：D174 陇南至广元，护照记录、独立足迹、票面及分享接收通过。`);
  } finally { await context.close(); }
}
async function checkBackup({browser,url},folder) {
  const ctx = await browser.newContext({acceptDownloads:true, serviceWorkers:"block"});
  try {
    const page = await ctx.newPage();
    await page.goto(url,{waitUntil:"domcontentloaded"});
    await page.waitForFunction(()=>typeof state!=="undefined" && state.map);
    await page.evaluate(()=>{
      const form = document.getElementById("journeyForm");
      for (const departure of ["08:00","12:00"]) {
        for (const [key,value] of Object.entries({train:"D174",date:"2026-11-26",from:"陇南",to:"广元",departure,note:"合成恢复测试"}))
          form.elements.namedItem(key).value=value;
        form.requestSubmit();
      }
    });
    assert.equal(await page.evaluate(()=>state.journeys.length),2);
    for(const [button,suffix] of [["exportPassport","json"],["exportPassportCSV","csv"]]) {
      const target=path.join(folder,"restore-fixture."+suffix);
      const download=page.waitForEvent("download");
      await page.locator("#"+button).evaluate(el=>el.click());
      await (await download).saveAs(target);
      const restored=await browser.newContext({serviceWorkers:"block"});
      try {
        const view=await restored.newPage();
        view.on("dialog",dialog=>dialog.accept());
        await view.goto(url,{waitUntil:"domcontentloaded"});
        for(const added of [2,0]) {
          await view.locator("#importPassport").setInputFiles(target);
          await view.waitForFunction(n=>document.querySelector("#appToast")?.textContent.includes(n ? `已导入 ${n} 条新记录` : "没有可写入的新记录"),added);
        }
        await view.reload({waitUntil:"domcontentloaded"});
        await view.waitForFunction(()=>typeof state!=="undefined" && state.map);
        assert.deepEqual(await view.evaluate(()=>state.journeys.map(j=>j.departure).sort()),["08:00","12:00"]);
      } finally {await restored.close();}
    }
    console.log("JSON 和 CSV 均保留同日同车同区间的两次发车，重复恢复后仍为两条。");
  } finally {await ctx.close();}
}
withBrowser(async options=>{
  const folder=process.env.ATLAS_CARD_QA || fs.mkdtempSync(path.join(os.tmpdir(),"atlas-card-output-"));
  console.log(folder);
  await check(options,false,folder);
  await check(options,true,folder);
  await checkBackup(options,folder);
}).catch(err=>{console.error(err);process.exitCode=1;});
