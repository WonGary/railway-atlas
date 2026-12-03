// 护照足迹“在地图上看”：合成的一条实乘记录画到主地图，提示栏可返回护照和清除。
// 只用随包资料与本地回环服务器，不读真实护照。
const assert = require("node:assert/strict");
const path = require("node:path");
const {withBrowser} = require("./check-history-network.cjs");
const folder = process.env.ATLAS_CARD_QA;

withBrowser(async ({browser, url}) => {
  for (const [label, viewport] of [["desktop", {width:1440, height:900}], ["phone", {width:390, height:844}]]) {
    const context = await browser.newContext({serviceWorkers:"block", viewport, isMobile:label === "phone", hasTouch:label === "phone"});
    const page = await context.newPage();
    const failures = [];
    page.on("pageerror", e => failures.push(e.message));
    await page.route("**/*", r => new URL(r.request().url()).origin === new URL(url).origin ? r.continue() : r.abort());
    await page.goto(url, {waitUntil:"domcontentloaded"});
    await page.waitForFunction(() => typeof state !== "undefined" && state.map);
    await page.evaluate(() => {
      setWorkspaceOpen(true); setWorkspaceView("experiences"); setExperiencePage("passport");
      state.journeys = [{train:"G337", from:"石家庄", to:"武汉", date:"2026-11-25", status:"travelled"}];
      renderPassport();
    });
    await page.locator("#footprintPanel summary").click();
    await page.waitForFunction(() => /已匹配 \d+ km/.test(document.getElementById("footprintStats").textContent), null, {timeout:60000});
    assert.equal(await page.locator("#footprintOnMap").isEnabled(), true);
    const before = await page.evaluate(() => { let n = 0; state.map.eachLayer(() => n++); return n; });
    await page.locator("#footprintOnMap").click();
    await page.waitForFunction(() => !document.getElementById("footprintBar").hidden);
    const text = await page.locator("#footprintBarText").textContent();
    assert.match(text, /乘坐足迹 · 1 段 · 约 \d+ km/);
    const after = await page.evaluate(() => { let n = 0; state.map.eachLayer(() => n++); return n; });
    assert.ok(after > before, "主地图没有新增足迹图层");
    if (label === "phone") assert.equal(await page.evaluate(() => document.querySelector(".app-shell").classList.contains("workspace-open")), false);
    await page.waitForTimeout(400); // 等抽屉收起的动画结束
    if (folder) await page.screenshot({path:path.join(folder, `footprint-on-map-${label}.png`)});
    await page.locator("#footprintBarBack").click();
    assert.equal(await page.evaluate(() => document.querySelector(".app-shell").classList.contains("workspace-open")), true);
    // 手机上抽屉会盖住提示栏：先收起抽屉再清除，和实际操作一致。
    if (label === "phone") { await page.evaluate(() => setWorkspaceOpen(false)); await page.waitForTimeout(400); }
    await page.locator("#footprintBarClose").click();
    assert.equal(await page.locator("#footprintBar").isHidden(), true);
    const cleared = await page.evaluate(() => { let n = 0; state.map.eachLayer(() => n++); return n; });
    assert.equal(cleared, before, "清除后主地图仍有足迹图层");
    assert.deepEqual(failures, []);
    await context.close();
  }
  console.log("PASS 足迹地图：桌面与手机都能把实乘区间画到主地图、返回护照并清除。");
});
