const assert = require("node:assert/strict");
const {chromium} = require("playwright-core");

async function main() {
  const browser = await chromium.launch({executablePath:process.env.RAILWAY_BROWSER});
  try {
    const page = await browser.newPage({locale:"zh-CN", timezoneId:"Asia/Shanghai", viewport:{width:1360,height:900},serviceWorkers:"block"});
    const origin = new URL(process.argv[2]).origin;
    await page.route(/^https?:/, route=>new URL(route.request().url()).origin===origin ? route.continue() : route.abort());
    await page.goto(process.argv[2], {waitUntil:"domcontentloaded"});
    await page.waitForFunction(() => typeof state !== "undefined" && state.corridor && state.map);
    async function board(name="菏泽") {
      await page.evaluate(name => showStationBoard(name), name);
      const panel = page.locator("#infoContent .station-directory");
      await panel.locator("input[type=date]").fill("2026-11-27");
      await panel.locator("[data-directory-group=trains] > summary").click();
      await panel.locator("input[type=search]").fill("V571");
      const row = panel.locator("summary").filter({hasText:/^V571/}).locator("..");
      await row.locator("summary").first().click();
      return row;
    }
    let row = await board();
    await row.getByLabel("下车站").selectOption({label:"浠水"});
    await row.getByRole("button",{name:"从本站上车"}).click();
    await page.waitForFunction(() => state.route?.stops[0].name === "菏泽" && state.route?.stops.at(-1).name === "浠水");
    const ride = await page.evaluate(() => {
      const route = state.route;
      if (!route.geometryAvailable || !route.referenceLegs.length) throw Error("乘车区间或全线背景缺少径路");
      return [route.serviceDate,route.originDate,route.stops[0].departure,route.stops.at(-1).arrival,
        Number(document.querySelector("#journeyProgress").value),route.stops.length,route.legs.length,route.referenceLegs.length];
    });
    assert.deepEqual(ride.slice(0,5),["2026-11-27","2026-11-26",7,482,420]);
    assert.equal(ride[5]-1,ride[6]);
    await page.locator("#recordRidden").click();
    const fields = await page.locator("#journeyForm").evaluate(form =>
      ["date","from","to","departure"].map(name => form.elements[name].value));
    assert.deepEqual(fields,["2026-11-27","菏泽","浠水","00:07"]);
    row = await board();
    await row.getByLabel("下车站").selectOption({label:"浠水"});
    await row.getByRole("button",{name:"制作路线明信片"}).click();
    await page.waitForFunction(() => cardRoute?.geometryAvailable && cardRoute.stops[0].name==="菏泽");
    const card = await page.evaluate(() => [document.querySelector("#postcardDate").value,cardRoute.stops.at(-1).name,
      cardRoute.legs.length,cardRoute.referenceLegs.length,document.querySelector("#downloadPostcard").disabled]);
    assert.deepEqual(card,["2026-11-27","浠水",ride[6],ride[7],false]);
    await page.locator("#postcardStyle").selectOption("night");
    const canvas = page.locator("#postcardPreview");
    const preview = () => canvas.evaluate(element => element.toDataURL());
    const withReference = await preview();
    if (process.argv[3]) {
      const download = page.waitForEvent("download");
      await page.locator("#downloadPostcard").click();
      await (await download).saveAs(process.argv[3]);
    }
    const toggle = page.locator("#cardTrainContext");
    const details = page.locator("details").filter({has:toggle}).last();
    if (!await toggle.isVisible()) await details.locator(":scope > summary").click();
    await toggle.uncheck();
    assert.notEqual(await preview(),withReference,"全线开关没有改变明信片");
    row = await board();
    await row.getByRole("button",{name:"看列车全程"}).click();
    await page.waitForFunction(() => state.route?.stops[0].name==="北京丰台" && state.route.serviceDate==="2026-11-26");
    console.log(JSON.stringify({ride,passport:fields,card,fullRun:true}));
  } finally { await browser.close(); }
}
main().catch(error => {console.error(error);process.exitCode=1;});
