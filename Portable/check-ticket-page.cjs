// Run with the existing Playwright setup, optionally passing the published map URL.
const assert = require("node:assert/strict");
const {readFileSync} = require("node:fs");
const {execFileSync} = require("node:child_process");
const {withBrowser} = require("./check-history-network.cjs");

// The map worker in r22.3 returned the same cached script for every query string.
const fixtures = {
  "/legacy-map.html": {contentType:"text/html", body:"<!doctype html><title>Legacy map</title>"},
  "/legacy-map-worker.js": {contentType:"application/javascript", body:`
self.addEventListener("install", e => e.waitUntil(self.skipWaiting()));
self.addEventListener("activate", e => e.waitUntil(self.clients.claim()));
self.addEventListener("fetch", e => {
  if (new URL(e.request.url).pathname.endsWith("/paper-ticket.js")) {
    e.respondWith(new Response("globalThis.PaperTicket = {};", {
      headers: {"Content-Type":"application/javascript", "X-Legacy-Map":"r22.3"}
    }));
  }
});`}};

async function assertStock(page, expected) {
  const {visible, ink, r, b} = await page.locator("#postcardPreview").evaluate(canvas => {
    const ctx = canvas.getContext("2d"), {width, height} = canvas;
    const {data} = ctx.getImageData(0, 0, width, height);
    let visible = 0, ink = 0;
    for (let i = 0; i < data.length; i += 4 * 17) {
      if (data[i+3] === 255) visible++;
      if (data[i+3] === 255 && Math.max(data[i], data[i+1], data[i+2]) < 130) ink++;
    }
    const [r, , b] = ctx.getImageData(96, 80, 1, 1).data;
    return {visible:visible / Math.ceil(width*height/17), ink, r, b};
  });
  assert.ok(visible > .95 && ink > 200, `Empty ${expected} preview: opacity ${visible}, ink ${ink}`);
  assert.ok(expected === "blue" ? b > r : r > b, `Incorrect ${expected} paper: R=${r}, B=${b}`);
}

withBrowser(async ({browser, url}) => {
  const root = new URL(url);
  const local = root.hostname === "127.0.0.1";
  const site = new URL(local ? "ticket/index.html" : "ticket/", root);
  if (local) {
    const legacy = await browser.newContext({colorScheme:"dark"});
    try {
      const page = await legacy.newPage();
      await page.goto(new URL("legacy-map.html", root).href);
      await page.evaluate(() => navigator.serviceWorker.register("/legacy-map-worker.js"));
      await page.waitForFunction(() => navigator.serviceWorker.controller);
      assert.equal(await page.evaluate(async () =>
        (await fetch("/paper-ticket.js?v=new")).headers.get("X-Legacy-Map")), "r22.3");
      await page.goto(site.href);
      await assertStock(page, "blue");
      await page.locator("#postcardStyle").selectOption("stock-red");
      await assertStock(page, "red");
    } finally { await legacy.close(); }
  }
  const context = await browser.newContext({colorScheme:"dark", viewport:{width:1280, height:880}, acceptDownloads:true});
  const page = await context.newPage();
  const errors = [], requests = [], badResponses = [];
  page.on("pageerror", e => errors.push(e.message));
  page.on("request", r => requests.push(r.url()));
  page.on("response", r => { if (r.status() >= 400) badResponses.push(`${r.status()} ${r.url()}`); });
  const field = id => page.locator("#" + id);
  async function download(button) {
    const [file] = await Promise.all([page.waitForEvent("download"), field(button).click()]);
    assert.equal(await file.failure(), null);
    return {name:file.suggestedFilename(), path:await file.path()};
  }
  try {
    assert.equal((await page.goto(site.href)).status(), 200);
    await assertStock(page, "blue");
    for (const scheme of ["light", "dark"]) {
      await page.emulateMedia({colorScheme:scheme});
      await field("postcardStyle").selectOption("stock-red");
      await assertStock(page, "red");
      await field("postcardStyle").selectOption("stock-blue");
      await assertStock(page, "blue");
    }
    await page.evaluate(() => PaperTicket.readyFonts());
    assert.equal(await field("downloadPostcard").isDisabled(), true);
    const preview = () => field("postcardPreview").evaluate(canvas => canvas.toDataURL());
    const empty = await preview();
    await field("postcardFrom").fill("北京西");
    assert.notEqual(await preview(), empty);
    assert.equal(await field("downloadPostcard").isDisabled(), true);
    for (const [id,value] of Object.entries({postcardFrom:"北京西", postcardTo:"南昌西", postcardTrain:"G337", postcardDate:"2026-01-30"})) {
      await field(id).fill(value);
    }
    await page.locator("details[data-group='seat'] > summary").click();
    await field("postcardSeatClass").selectOption("硬卧");
    for (const [id, value] of [["postcardCar","加7"], ["postcardSeat","0183"]]) {
      await field(id).selectOption("__other");
      await field(id+"Other").fill(value);
    }
    await field("postcardPrice").fill("212");
    const ticket = await page.evaluate(() => RailwayTicketFace.readData(null));
    assert.equal(ticket.place.line, "加7车018号上铺");
    assert.equal(ticket.price, "212.0");
    await page.locator("details[data-group='numbers'] > summary").click();
    await field("postcardTicketNo").fill("A000109");
    const png = await download("downloadPostcard");
    assert.match(png.name, /^STOCKBLUE-20260130-G337-BJX-NCX\.png$/);
    const pngBytes = readFileSync(png.path);
    assert.equal(pngBytes.toString("hex", 0, 8), "89504e470d0a1a0a");
    assert.deepEqual([pngBytes.readUInt32BE(16), pngBytes.readUInt32BE(20)], [1280,808]);
    await page.locator("#cardOutput > summary").click();
    const pdf = await download("exportCardFormat");
    const pdfBytes = readFileSync(pdf.path);
    assert.match(pdf.name, /\.pdf$/);
    assert.equal(pdfBytes.toString("ascii",0,8), "%PDF-1.4");
    assert.match(pdfBytes.subarray(-60).toString("ascii"), /%%EOF/);
    await field("nextTicket").click();
    assert.equal(await field("postcardTicketNo").inputValue(), "A000110");
    await field("postcardStyle").selectOption("stock-red");
    await field("savePostcardCollection").click();
    await page.reload();
    await page.locator("#postcardCollectionGroup > summary").click();
    assert.equal(await page.locator(".postcard-saved").count(), 2);
    await page.locator(".load-postcard").last().click();
    assert.equal(await field("postcardTicketNo").inputValue(),"A000109");
    assert.equal(await page.evaluate(() => RailwayTicketFace.readData(null).place.line),"加7车018号上铺");
    await field("postcardSelectAll").check();
    const zip = await download("zipPostcardCollection");
    assert.match(zip.name, /2张\.zip$/);
    execFileSync("unzip", ["-t", zip.path], {stdio:"pipe"});
    await page.setViewportSize({width:390,height:844});
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    assert.deepEqual(errors, []);
    assert.deepEqual(badResponses, []);
    const remoteOrMap = requests.filter(raw => {
      if (!raw.startsWith("http")) return false;
      const request = new URL(raw);
      return request.origin !== site.origin || /\/(?:app\.js|leaflet\.js|vector\.js|card-map\.js|data\/rail\/|data\/metro\/)/.test(request.pathname);
    });
    assert.deepEqual(remoteOrMap, []);
    console.log("Empty red and blue previews in both themes, live edits, 1280×808 PNG, PDF, serial increment, album reload and two-card ZIP passed. " + site.href);
  } finally { await context.close(); }
}, fixtures).catch(error => { console.error(error); process.exitCode = 1; });
