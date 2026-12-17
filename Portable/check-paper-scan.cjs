// 所有票号、站名组合和金额均为测试输入。接口只用二维码长度和前八位，无需保存完整票码。
const assert = require("node:assert/strict");
const path = require("node:path");
const fs = require("node:fs");
const vm = require("node:vm");

const parser = process.argv[2] || path.join(__dirname, "../Web/station-directory/paper-scan.js");
const context = vm.createContext({});
vm.runInContext(fs.readFileSync(parser, "utf8"), context, {filename: parser});
const read = context.RailwayPaperScan.read;

function scan(printed, prefix = "25007010", extra = {}) {
  const line = (text, x, y) => ({text, x, y, w: 0.18, h: 0.02, confidence: 0.9});
  const lines = [
    line("北京南站", 0.10, 0.45), line("上海虹桥站", 0.60, 0.45),
    line("2025年01月20日 08:30开", 0.30, 0.50), line("¥10.50元", 0.40, 0.62),
    line("仅供报销使用", 0.30, 0.70),
  ];
  if (printed) lines.unshift(line(printed, 0.10, 0.40));
  return read({lines, qr: {kind: "digits", length: 144, numberPrefix: prefix, ...extra}});
}

for (const [code, letter] of [["00", "A"], ["03", "D"], ["05", "F"], ["16", "Q"], ["19", "T"], ["25", "Z"]]) {
  assert.equal(scan(letter + "007010", code + "007010").numberCheck, "match");
}
assert.equal(scan("Z00701O").numberCheck, "match");
assert.equal(scan("Z007011").numberCheck, "conflict");
const empty = scan("");
assert.equal(empty.ticket.printedNumber, "");
assert.match(empty.qrMessage, /Z007010/);
for (const [prefix, extra] of [["26007010", {}], ["2X007010", {}], ["2500701", {}],
                               ["25007010", {length: 18}], ["25007010", {kind: "multiple"}]]) {
  assert.equal(scan("Z007010", prefix, extra).numberCheck, undefined);
}
assert.match(scan("Z007010", "", {kind: "multiple"}).qrMessage, /多个二维码/);
console.log("纸票号自检通过：合成数据覆盖一致、冲突、模糊字符、缺号及无效输入。");
