// Digits 6–10 must come out the same on the web and in the Swift app.
// Fixtures were produced by Web/sale-code.js; Sources/RailwayAtlas/Models/TicketSaleCode.swift
// implements the same hash. When `swift` is available, the Swift side is compared too.
import assert from "node:assert/strict";
import fs from "node:fs";
import {execFileSync} from "node:child_process";
import {createRequire} from "node:module";
import {fileURLToPath} from "node:url";
import {join} from "node:path";
import os from "node:os";

const require = createRequire(import.meta.url);
const root = fileURLToPath(new URL("..", import.meta.url));
const sale = require(join(root, "Web/sale-code.js"));
const table = JSON.parse(fs.readFileSync(join(root, "Web/station-directory/ticket-sale-codes.json"), "utf8"));

const fixtures = [
  ["北京西|南昌西|2026-12-03|G337", "32004", "29004", 1377064933],
  ["麻城|南昌|2025-05-01|K1", "01080", "23080", 933259646],
  ["上海虹桥|广州南|2026-01-31|G99", "03046", "21046", 2259601092],
  ["", "32084", "28084", 1947474976],
];
for (const [seed, station, agency, hash] of fixtures) {
  assert.equal(sale.hash(seed), hash, `hash ${seed}`);
  assert.equal(sale.generate(seed), station, `station ${seed}`);
  assert.equal(sale.generate(seed, {agency: true}), agency, `agency ${seed}`);
}

// Every generated code lies inside a range the sources mark as printed at a sales window.
const allowed = table.saleMethod.ranges.filter(r => r.useForGenerated === true);
const windows = table.window.ranges.find(r => r.useForGenerated === true);
for (let i = 0; i < 5000; i++) {
  const code = sale.generate(`fixture-${i}`);
  const method = Number(code.slice(0, 2)), window = Number(code.slice(2));
  assert.ok(allowed.some(r => method >= r.from && method <= r.to), code);
  assert.ok(window >= windows.from && window <= windows.to, code);
  const agent = Number(sale.generate(`fixture-${i}`, {agency: true}).slice(0, 2));
  assert.ok(agent >= 20 && agent <= 29);
}
assert.equal(sale.describe("32004"), "自动售票 · 窗口 4");
assert.equal(sale.describe("00010"), "车站发售 · 窗口 10");

let swift = "skipped (no swiftc)";
try { execFileSync("swiftc", ["--version"], {stdio: "ignore"}); swift = ""; } catch {}
if (!swift) {
  const dir = fs.mkdtempSync(join(os.tmpdir(), "sale-code-"));
  try {
    const source = fs.readFileSync(join(root, "Sources/RailwayAtlas/Models/TicketSaleCode.swift"), "utf8");
    const main = fixtures.map(([seed]) =>
      `print(TicketSaleCode.hash(${JSON.stringify(seed)}), TicketSaleCode.generate(seed: ${JSON.stringify(seed)}), TicketSaleCode.generate(seed: ${JSON.stringify(seed)}, agency: true))`
    ).join("\n");
    fs.writeFileSync(join(dir, "TicketSaleCode.swift"), source);
    fs.writeFileSync(join(dir, "main.swift"), main + "\n");
    execFileSync("swiftc", ["-O", "-o", join(dir, "check"), join(dir, "TicketSaleCode.swift"), join(dir, "main.swift")], {stdio: "inherit"});
    const rows = execFileSync(join(dir, "check"), {encoding: "utf8"}).trim().split("\n");
    rows.forEach((row, i) => {
      const [hash, station, agency] = row.split(" ");
      const [seed, wantStation, wantAgency, wantHash] = fixtures[i];
      assert.equal(Number(hash), wantHash, `swift hash ${seed}`);
      assert.equal(station, wantStation, `swift station ${seed}`);
      assert.equal(agency, wantAgency, `swift agency ${seed}`);
    });
    swift = "matches";
  } finally { fs.rmSync(dir, {recursive: true, force: true}); }
}
console.log(`售票方式与窗口码检查通过：网页 ${fixtures.length} 组固定值，Swift ${swift}。`);
