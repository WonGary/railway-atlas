// 本机明信片合集：多选打包 ZIP、批量删除、单独删除。只用随包资料。
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {withBrowser} = require("./check-history-network.cjs");

withBrowser(async ({browser, url}) => {
  const context = await browser.newContext({serviceWorkers:"block", viewport:{width:1280, height:900}, acceptDownloads:true});
  const page = await context.newPage();
  const failures = [];
  page.on("pageerror", error => failures.push(error.message));
  await page.route("**/*", route => new URL(route.request().url()).origin === new URL(url).origin ? route.continue() : route.abort());
  await page.goto(url, {waitUntil:"domcontentloaded"});
  await page.waitForFunction(() => typeof state !== "undefined" && state.map && state.routes.length);
  await page.evaluate(() => {
    setWorkspaceOpen(true); setWorkspaceView("experiences"); setExperiencePage("postcard");
    document.getElementById("postcardCollectionGroup").open = true;
    Object.assign(document.getElementById("postcardStyle"), {value:"red"});
    for (const [id, value] of Object.entries({postcardFrom:"陇南", postcardTo:"广元", postcardTrain:"D174",
      postcardDate:"2026-11-26", postcardCaption:"合成测试"})) document.getElementById(id).value = value;
    savePostcardCollection();
    document.getElementById("postcardTrain").value = "D174";
    document.getElementById("postcardCaption").value = "合成测试二";
    savePostcardCollection();
  });
  assert.equal(await page.evaluate(() => state.postcards.length), 2);
  assert.equal(await page.locator(".postcard-saved").count(), 2);

  // 单选一张打包，检查 ZIP 头与文件名。
  await page.locator(".select-postcard").first().check();
  assert.equal(await page.locator("#postcardSelectionCount").textContent(), "1 张");
  assert.equal(await page.locator("#zipPostcardCollection").isDisabled(), false);
  const [download] = await Promise.all([
    page.waitForEvent("download", {timeout:120000}),
    page.locator("#zipPostcardCollection").click()
  ]);
  const archive = fs.readFileSync(await download.path());
  assert.equal(archive.readUInt32LE(0), 0x04034b50, "ZIP local header");
  const names = [];
  for (let offset = 0; archive.readUInt32LE(offset) === 0x04034b50;) {
    const size = archive.readUInt32LE(offset + 18), nameLength = archive.readUInt16LE(offset + 26), extra = archive.readUInt16LE(offset + 28);
    names.push(archive.subarray(offset + 30, offset + 30 + nameLength).toString());
    offset += 30 + nameLength + extra + size;
  }
  assert.equal(names.length, 1);
  assert.match(names[0], /^.+\.png$/);
  assert.equal(archive.readUInt32LE(archive.length - 22), 0x06054b50, "ZIP end record");

  // 全选、批量删除。
  await page.locator("#postcardSelectAll").check();
  assert.equal(await page.locator("#postcardSelectionCount").textContent(), "2 张");
  page.once("dialog", dialog => dialog.accept());
  await page.locator("#removePostcards").click();
  assert.equal(await page.evaluate(() => state.postcards.length), 0);
  assert.match(await page.locator("#postcardCollection").textContent(), /还没有保存的明信片/);

  // 重新收藏两张，单独删除一张。
  await page.evaluate(() => {
    document.getElementById("postcardCaption").value = "单独删除";
    savePostcardCollection(); savePostcardCollection();
  });
  await page.locator(".remove-postcard").first().click();
  assert.equal(await page.evaluate(() => state.postcards.length), 1);
  assert.equal(await page.locator(".postcard-saved").count(), 1);
  assert.deepEqual(failures, []);
  await context.close();
  console.log("PASS 明信片合集：多选打包 ZIP、全选批量删除、单独删除。");
});
