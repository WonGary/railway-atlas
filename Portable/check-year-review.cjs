// 网页年度回顾：两年的合成实乘记录，核对统计、切换年份、画到主地图与导出卡片尺寸。只用随包资料。
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {withBrowser} = require("./check-history-network.cjs");
const folder = process.env.ATLAS_CARD_QA;

withBrowser(async ({browser, url}) => {
  const context = await browser.newContext({serviceWorkers:"block", viewport:{width:1440, height:900}, acceptDownloads:true});
  const page = await context.newPage();
  const failures = [];
  page.on("pageerror", e => failures.push(e.message));
  await page.route("**/*", r => new URL(r.request().url()).origin === new URL(url).origin ? r.continue() : r.abort());
  await page.goto(url, {waitUntil:"domcontentloaded"});
  await page.waitForFunction(() => typeof state !== "undefined" && state.map);
  await page.evaluate(() => {
    setWorkspaceOpen(true); setWorkspaceView("experiences"); setExperiencePage("passport");
    state.journeys = [
      // 随包时刻表只覆盖 2026 年 11 月下旬前后；甲东、乙南是虚构站，用来核对“未匹配”。
      {train:"G337", from:"石家庄", to:"武汉", date:"2026-11-25", status:"travelled"},
      {train:"G337", from:"石家庄", to:"武汉", date:"2026-11-24", status:"travelled"},
      {train:"D174", from:"陇南", to:"广元", date:"2026-11-26", status:"travelled"},
      {train:"K1", from:"甲东", to:"乙南", date:"2026-07-10", status:"travelled"},
      {train:"D174", from:"陇南", to:"广元", date:"2025-11-26", status:"travelled"},
      {train:"G1", from:"北京南", to:"上海虹桥", date:"2026-05-01", status:"needsReview"},
    ];
    renderPassport();
  });
  assert.equal(await page.locator("#yearReviewValue").textContent(), "2026 · 4 次");
  await page.locator("#yearReview > summary").click();
  await page.waitForFunction(() => document.getElementById("yearReviewExport").disabled === false, null, {timeout:60000});
  const tiles = await page.locator("#yearReviewTiles strong").allTextContents();
  assert.equal(tiles[0], "4"); assert.match(tiles[1], /^\d[\d,]*$/); assert.equal(tiles[2], "6"); assert.equal(tiles[3], "3");
  assert.equal(await page.locator(".year-month i.on").count(), 2);
  assert.deepEqual(await page.locator(".year-kind").allTextContents(), ["高速 2", "动车 1", "快速 1"]);
  assert.match(await page.locator("#yearReviewHighlights").textContent(), /最常坐G337 · 2 次/);
  assert.match(await page.locator("#yearReviewNote").textContent(), /另有 1 程还没匹配到轨迹/);
  // 画到主地图
  await page.locator("#yearReviewMap").click();
  await page.waitForFunction(() => !document.getElementById("footprintBar").hidden);
  assert.match(await page.locator("#footprintBarText").textContent(), /^2026 年足迹 · 2 条径路 · 3 程 · 约 [\d,]+ km$/);
  await page.locator("#footprintBarClose").click();
  // 导出卡片
  const [download] = await Promise.all([page.waitForEvent("download"), page.locator("#yearReviewExport").click()]);
  assert.equal(download.suggestedFilename(), "铁路年度回顾-2026.png");
  const file = await download.path(), png = fs.readFileSync(file);
  assert.equal(png.readUInt32BE(16), 1080); assert.equal(png.readUInt32BE(20), 1350);
  if (folder) { fs.mkdirSync(folder, {recursive:true}); fs.copyFileSync(file, path.join(folder, "year-card-web.png")); await page.screenshot({path:path.join(folder, "year-review-web.png")}); }
  // 切换年份
  await page.locator("#yearReviewYear").selectOption("2025");
  await page.waitForFunction(() => document.querySelector("#yearReviewTiles strong")?.textContent === "1");
  assert.equal(await page.locator("#yearReviewValue").textContent(), "2025 · 1 次");
  assert.deepEqual(failures, []);
  await context.close();
  console.log("PASS 年度回顾：两年统计、月份与车型、亮点、地图与 1080 × 1350 卡片导出。");
});
