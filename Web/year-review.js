/* 年度回顾：只统计归属本人且标为“已乘坐”的记录；里程只含能匹配到轨迹的区间。数据只在本机计算。 */
const YearReview = (() => {
  const kindNames = {G:"高速", D:"动车", C:"城际", Z:"直达", T:"特快", K:"快速"};
  const kindOrder = ["高速","动车","城际","直达","特快","快速","普速"];
  const routeCache = new Map();
  let year = "", version = 0, geography;

  const rides = () => state.journeys.filter(r => r.status === "travelled" && personalPassenger(r));
  const years = () => [...new Set(rides().map(r => String(r.date || "").slice(0, 4)).filter(y => /^\d{4}$/.test(y)))].sort().reverse();
  const keyOf = r => JSON.stringify([r.train, r.date, r.from, r.to, r.departure || ""]);
  const km = metres => Math.round(metres / 1000).toLocaleString("zh-CN");
  const kindOf = train => kindNames[String(train || "").charAt(0).toUpperCase()] || "普速";

  function metresOf(legs) {
    let m = 0;
    for (const leg of legs) for (let i = 1; i < leg.length; i++) m += L.latLng(leg[i - 1]).distanceTo(L.latLng(leg[i]));
    return m;
  }

  // 按年份取轨迹，结果按行程缓存；分批计算，避免一次打开全部径路分组。
  async function sectionsFor(list) {
    const result = [];
    for (let offset = 0; offset < list.length; offset += 8) {
      const batch = list.slice(offset, offset + 8);
      const routes = await Promise.all(batch.map(async r => {
        const key = keyOf(r);
        if (!routeCache.has(key)) {
          const request=passengerSection(r).catch(() => {
            if (routeCache.get(key)===request) routeCache.delete(key);
            return null;
          });
          routeCache.set(key,request);
        }
        return routeCache.get(key);
      }));
      routes.forEach((route, i) => {
        if (route?.legs?.length) result.push({ride: batch[i], legs: route.legs, dashed:JourneyKeepsakes.referenceIndices(route), length: metresOf(route.legs)});
      });
    }
    return result;
  }

  function summary(list, sections) {
    const months = Array(12).fill(0), trains = new Map(), routes = new Map(), kinds = new Map();
    for (const r of list) {
      const m = Number(String(r.date).slice(5, 7)); if (m >= 1 && m <= 12) months[m - 1]++;
      if (r.train) { trains.set(r.train, (trains.get(r.train) || 0) + 1); kinds.set(kindOf(r.train), (kinds.get(kindOf(r.train)) || 0) + 1); }
      if (r.from && r.to) { const k = `${r.from} → ${r.to}`; routes.set(k, (routes.get(k) || 0) + 1); }
    }
    const top = map => [...map].filter(([, n]) => n > 1).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))[0];
    const sorted = [...list].sort((a, b) => `${a.date} ${a.departure || ""}`.localeCompare(`${b.date} ${b.departure || ""}`));
    return {
      count: list.length,
      stations: new Set(list.flatMap(r => [r.from, r.to]).filter(Boolean)).size,
      trains: trains.size,
      metres: sections.reduce((s, x) => s + x.length, 0),
      unmatched: list.length - sections.length,
      months, kinds: kindOrder.filter(k => kinds.has(k)).map(k => [k, kinds.get(k)]),
      topTrain: top(trains), topRoute: top(routes),
      longest: sections.reduce((a, b) => !a || b.length > a.length ? b : a, null),
      first: sorted[0], last: sorted.at(-1)
    };
  }

  function refreshSummary() {
    const all = years();
    if (!year || !all.includes(year)) year = all[0] || "";
    const select = $("yearReviewYear");
    if (select) {
      select.replaceChildren(...all.map(y => new Option(y, y)));
      select.value = year; select.disabled = all.length < 2;
    }
    const count = rides().filter(r => String(r.date).startsWith(year)).length;
    if ($("yearReviewValue")) $("yearReviewValue").textContent = year ? `${year} · ${count} 次` : "还没有实乘记录";
  }

  async function render() {
    refreshSummary();
    if (!$("yearReview")?.open) return;
    const run = ++version, list = rides().filter(r => String(r.date).startsWith(year));
    const tiles = $("yearReviewTiles"), note = $("yearReviewNote");
    $("yearReviewMap").disabled = $("yearReviewExport").disabled = true;
    if (!list.length) { tiles.replaceChildren(); note.textContent = "归属本人且标为“已乘坐”的记录会出现在这里。"; return; }
    let s = summary(list, []);
    draw(s, true);
    note.textContent = `正在匹配 ${list.length} 程的轨迹…`;
    const sections = await sectionsFor(list);
    if (run !== version) return;
    s = summary(list, sections);
    draw(s, false);
    note.textContent = s.unmatched ? `另有 ${s.unmatched} 程还没匹配到轨迹，未计入里程和地图。` : "";
    $("yearReviewMap").disabled = !sections.length;
    $("yearReviewExport").disabled = false;
    $("yearReviewMap").onclick = () => JourneyKeepsakes.showOnMainMap(sections.map(x => ({id:x.ride.id, legs:x.legs, dashed:x.dashed, train:x.ride.train, date:x.ride.date, from:x.ride.from, to:x.ride.to, length:x.length})), "travelled", `${year} 年足迹`);
    $("yearReviewExport").onclick = () => exportCard(s, sections);
  }

  function draw(s, pending) {
    const tile = (value, label) => `<div><strong>${value}</strong><span>${label}</span></div>`;
    $("yearReviewTiles").innerHTML = tile(s.count, "次乘车") + tile(pending ? "…" : km(s.metres), "公里") + tile(s.stations, "座车站") + tile(s.trains, "个车次");
    const peak = Math.max(1, ...s.months);
    $("yearReviewMonths").innerHTML = s.months.map((n, i) =>
      `<span class="year-month" title="${i + 1} 月 ${n} 次"><i style="height:${Math.max(3, 44 * n / peak)}px" class="${n ? "on" : ""}"></i><b>${i + 1}</b></span>`).join("");
    $("yearReviewKinds").innerHTML = s.kinds.map(([k, n]) => `<span class="year-kind">${k} ${n}</span>`).join("");
    const rows = [];
    if (s.longest) rows.push(["最远一程", `${s.longest.ride.train} · ${s.longest.ride.from} → ${s.longest.ride.to} · ${km(s.longest.length)} km`]);
    if (s.topTrain) rows.push(["最常坐", `${s.topTrain[0]} · ${s.topTrain[1]} 次`]);
    if (s.topRoute) rows.push(["最常往来", `${s.topRoute[0]} · ${s.topRoute[1]} 次`]);
    if (s.first) rows.push(["第一程", `${s.first.date} · ${s.first.train || "车次未记"} · ${s.first.from} → ${s.first.to}`]);
    if (s.last && s.count > 1) rows.push(["最后一程", `${s.last.date} · ${s.last.train || "车次未记"} · ${s.last.from} → ${s.last.to}`]);
    $("yearReviewHighlights").innerHTML = rows.map(([k, v]) => `<dt>${k}</dt><dd>${escapeHTML(v)}</dd>`).join("");
  }

  // 导出 1080 × 1350 的年度卡片：标题、年度足迹简图、三个数字、亮点和月份条。
  async function exportCard(s, sections) {
    geography ??= await fetch("./station-directory/card-geography.json").then(r => r.json()).catch(() => ({coastLines: []}));
    const canvas = document.createElement("canvas"); canvas.width = 1080; canvas.height = 1350;
    const c = canvas.getContext("2d");
    const ink = {paper:"#f9f9f6", panel:"#f1f2ee", text:"#14212a", muted:"#5f6b70", route:"#0b5c8c", border:"#9aa4a3"};
    const sans = '"PingFang SC","Microsoft YaHei",sans-serif', serif = '"Songti SC","Noto Serif SC","STSong",serif';
    c.fillStyle = ink.paper; c.fillRect(0, 0, 1080, 1350);
    c.fillStyle = ink.text; c.font = `700 92px ${serif}`; c.fillText(year, 60, 150);
    const yearWidth = c.measureText(year).width;
    c.font = `600 40px ${serif}`; c.fillText("铁路年度回顾", 80 + yearWidth, 146);
    c.font = `500 26px ${sans}`; c.fillStyle = ink.muted; c.textAlign = "right"; c.fillText("铁道漫游", 1020, 146); c.textAlign = "left";
    // 地图
    const box = {x:60, y:200, w:960, h:600};
    c.fillStyle = ink.panel; c.beginPath(); c.roundRect(box.x, box.y, box.w, box.h, 16); c.fill();
    const points = sections.flatMap(x => x.legs.flat());
    if (points.length) {
      let [s0, w0, n0, e0] = [90, 180, -90, -180];
      for (const [lat, lon] of points) { s0 = Math.min(s0, lat); n0 = Math.max(n0, lat); w0 = Math.min(w0, lon); e0 = Math.max(e0, lon); }
      const midLat = (s0 + n0) / 2, cos = Math.max(.1, Math.cos(midLat * Math.PI / 180));
      const scale = Math.min((box.w - 120) / Math.max(.05, (e0 - w0) * cos), (box.h - 100) / Math.max(.05, n0 - s0));
      const cx = (w0 + e0) / 2, cy = midLat;
      const xy = (lat, lon) => [box.x + box.w / 2 + (lon - cx) * cos * scale, box.y + box.h / 2 - (lat - cy) * scale];
      c.save(); c.beginPath(); c.roundRect(box.x, box.y, box.w, box.h, 16); c.clip();
      c.strokeStyle = ink.border; c.lineWidth = 1.6;
      for (const line of [...(geography.coastLines || []), ...(geography.hainan || [])]) {
        const pts = line.points || line; c.beginPath();
        pts.forEach(([lat, lon], i) => { const [x, y] = xy(lat, lon); i ? c.lineTo(x, y) : c.moveTo(x, y); }); c.stroke();
      }
      c.strokeStyle = ink.route; c.lineWidth = 5; c.lineCap = "round"; c.lineJoin = "round";
      const routes = JourneyKeepsakes.mergeRoutes(sections.map(x => ({id:x.ride.id, legs:x.legs,dashed:x.dashed})));
      const heat = JourneyKeepsakes.heatEnabled();
      const max = routes.reduce((n,g)=>Math.max(n,g.items.length),0);
      for (const route of routes) {
        const style=JourneyKeepsakes.lineStyle(route,max,ink.route,heat);
        c.strokeStyle=style.color; c.lineWidth=style.weight*1.8; c.setLineDash(style.dashArray ? [12,8] : []);
        for (const leg of route.legs) {
          c.beginPath(); leg.forEach(([lat, lon], i) => { const [px, py] = xy(lat, lon); i ? c.lineTo(px, py) : c.moveTo(px, py); }); c.stroke();
        }
      }
      c.setLineDash([]); c.lineWidth = 5; c.strokeStyle = ink.route;
      c.font = `500 24px ${sans}`;
      const named = new Set();
      for (const x of sections) for (const [name, [lat, lon]] of [[x.ride.from, x.legs[0][0]], [x.ride.to, x.legs.at(-1).at(-1)]]) {
        const [px, py] = xy(lat, lon); c.fillStyle = ink.route; c.beginPath(); c.arc(px, py, 6, 0, Math.PI * 2); c.fill();
        if (!named.has(name) && named.size < 14) { named.add(name); c.fillStyle = ink.text; c.fillText(name, px + 10, py - 8); }
      }
      c.restore();
    } else {
      c.fillStyle = ink.muted; c.font = `500 28px ${sans}`; c.textAlign = "center";
      c.fillText("本年行程尚未匹配到轨迹", box.x + box.w / 2, box.y + box.h / 2); c.textAlign = "left";
    }
    // 数字
    [[s.count, "次乘车"], [km(s.metres), "公里"], [s.stations, "座车站"]].forEach(([value, label], i) => {
      const x = 60 + i * 330;
      c.fillStyle = ink.text; c.font = `600 72px ${sans}`; c.fillText(String(value), x, 910);
      c.fillStyle = ink.muted; c.font = `400 26px ${sans}`; c.fillText(label, x, 952);
    });
    // 亮点
    const lines = [];
    if (s.longest) lines.push(["最远一程", `${s.longest.ride.train} ${s.longest.ride.from} → ${s.longest.ride.to} · ${km(s.longest.length)} km`]);
    if (s.topTrain) lines.push(["最常坐", `${s.topTrain[0]} · ${s.topTrain[1]} 次`]);
    if (s.first && s.last) lines.push(["首末", `${s.first.date} ${s.first.from} → ${s.first.to} ／ ${s.last.date} ${s.last.from} → ${s.last.to}`]);
    lines.forEach(([k, v], i) => {
      const y = 1020 + i * 46;
      c.fillStyle = ink.muted; c.font = `400 24px ${sans}`; c.fillText(k, 60, y);
      c.fillStyle = ink.text; c.font = `400 26px ${sans}`; c.fillText(v, 190, y, 830);
    });
    // 月份条
    const peak = Math.max(1, ...s.months);
    s.months.forEach((n, i) => {
      const x = 60 + i * 80, h = Math.max(6, 70 * n / peak);
      c.fillStyle = n ? ink.route : "#d9ddda"; c.beginPath(); c.roundRect(x, 1250 - h, 56, h, 6); c.fill();
      c.fillStyle = ink.muted; c.font = `400 18px ${sans}`; c.textAlign = "center"; c.fillText(String(i + 1), x + 28, 1278); c.textAlign = "left";
    });
    c.fillStyle = ink.muted; c.font = `400 18px ${sans}`; c.fillText("数据只保存在本机 · Natural Earth", 60, 1318);
    const blob = await new Promise(resolve => canvas.toBlob(resolve, "image/png"));
    if (blob) downloadFile(`铁路年度回顾-${year}.png`, blob);
  }

  function setup() {
    window.addEventListener("atlas-directory",({detail})=>{
      if (!detail.done) return;
      routeCache.clear();
      if ($("yearReview").open) void render();
    });
    $("yearReview").addEventListener("toggle", render);
    $("yearReviewYear").addEventListener("change", event => { year = event.target.value; render(); });
  }
  return {setup, render, refreshSummary};
})();
