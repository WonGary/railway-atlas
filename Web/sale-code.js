// Sale-method and window digits (positions 6–10 of the bottom serial).
// Ranges come from Web/station-directory/ticket-sale-codes.json; the published sources give
// ranges only, so generated values stay inside the ranges a ticket office would print.
// The Swift side (TicketSaleCode in RailwayPostcardView.swift) uses the same hash and rules:
// keep both in step and run Portable/check-sale-codes.mjs after changing either.
(() => {
  "use strict";
  // Ranges are inlined so the editor works before the JSON loads and in the offline worker.
  const station = [{from:0,to:9,weight:6},{from:10,to:19,weight:1},{from:30,to:39,weight:3}];
  const agency = [{from:20,to:29,weight:2}];
  const windows = {from:1,to:200};
  // FNV-1a over UTF-16 code units, then a splitmix-style finaliser; identical in Swift.
  function hash(text) {
    let h = 0x811c9dc5;
    for (const unit of String(text)) {
      for (let i = 0; i < unit.length; i++) { h ^= unit.charCodeAt(i); h = Math.imul(h, 0x01000193) >>> 0; }
    }
    h ^= h >>> 16; h = Math.imul(h, 0x7feb352d) >>> 0;
    h ^= h >>> 15; h = Math.imul(h, 0x846ca68b) >>> 0;
    h ^= h >>> 16;
    return h >>> 0;
  }
  function pick(ranges, value) {
    const total = ranges.reduce((sum, r) => sum + r.weight * (r.to - r.from + 1), 0);
    let slot = value % total;
    for (const r of ranges) {
      const size = r.weight * (r.to - r.from + 1);
      if (slot < size) return r.from + Math.floor(slot / r.weight);
      slot -= size;
    }
    return ranges[0].from;
  }
  /// Five digits for the given seed. `agency` selects the 20–29 range used by ticket agents.
  function generate(seed, {agency: isAgency = false} = {}) {
    const a = hash(`sale|${seed}`), b = hash(`window|${seed}`);
    const method = pick(isAgency ? agency : station, a);
    const window = windows.from + b % (windows.to - windows.from + 1);
    return String(method).padStart(2, "0") + String(window).padStart(3, "0");
  }
  function describe(code) {
    if (!/^\d{5}$/.test(String(code))) return "";
    const method = Number(code.slice(0, 2)), window = Number(code.slice(2));
    const kind = method <= 9 ? "车站发售" : method <= 19 ? "预约预订" : method <= 29 ? "代售"
      : method <= 39 ? "自动售票" : method <= 49 ? "备用" : method >= 90 && method <= 98 ? "管理"
      : method === 99 ? "技术维护" : "未定义";
    const place = window === 0 ? "窗口 000" : window <= 200 ? `窗口 ${window}` : window <= 255 ? `管理窗口 ${window}` : `编号 ${window}`;
    return `${kind} · ${place}`;
  }
  const api = Object.freeze({hash, generate, describe});
  if (typeof module === "object" && module.exports) module.exports = api;
  globalThis.TicketSaleCode = api;
})();
