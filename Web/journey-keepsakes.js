/* Public ride links describe a timetable interval. The passport stays on this device. */
const JourneyKeepsakes = (() => {
  const publicSite = "https://wongary.github.io/railway-atlas/";
  const activityKey = "railway-atlas-passport-activity-v1";
  const stampTitles = {travelled:"乘坐章", simulated:"模拟章", browsed:"浏览章"};
  const colours = {travelled:"#a34236", simulated:"#226f85", browsed:"#657448"};
  let miniMap, routeLayer, footprintVersion = 0, shareVersion = 0, sharedLink = "", openVersion = 0;
  // 最近一次核对出的区间，供“在地图上看”画到主地图上。
  let drawnRoutes = [], drawnKind = "travelled", mainFootprint;
  function idFor(item) {
    const key=[item.train,item.date,item.from,item.to,item.departure||""],t=item.timetable;
    if(t?.selectedSection&&Array.isArray(t.stops)&&RailLibrary.callRanges(t.stops.map(s=>s.station??s.name),item.from,item.to).length>1)
      key.push(t.selectedSection);
    return JSON.stringify(key);
  }

  function recordedSection(route) {
    const first = route?.stops?.[0], last = route?.stops?.at(-1);
    if (!route?.serviceDate || !first || !last || !Number.isFinite(first.departure)) return null;
    return {date:StationCatalog.day(route.serviceDate, Math.floor(first.departure / 1440)), train:route.train,
      from:first.name, to:last.name, departure:formatClock(first.departure % 1440), source:"journey"};
  }

  function remember(route, kind) {
    const entry = recordedSection(route);
    if (!entry) return;
    const history = readStored(activityKey, []);
    if (!Array.isArray(history)) return;
    const key = idFor(entry);
    if (history.some(item => item.kind === kind && item.key === key)) return;
    writeStored(activityKey, [{...entry, kind, key}, ...history].slice(0, 1000));
  }

  function saveRide() {
    const entry = recordedSection(state.route);
    if (!entry) return showToast("请先选择车次和乘车区间。");
    const form = $("journeyForm");
    setWorkspaceView("experiences");
    setWorkspaceOpen(true);
    setExperiencePage("passport");
    $("journeyFormGroup").open = true;
    for (const name of ["date","train","from","to","departure"]) form.elements[name].value = entry[name];
    if (form.dataset.routeKey !== idFor(entry)) {
      form.elements.fare.value = ""; form.elements.fare.setCustomValidity("");
    }
    form.elements.status.value = "travelled";
    form.dataset.routeKey = idFor(entry);
    form.scrollIntoView({block:"nearest"});
    showToast("请核对日期和区间，点「保存记录」记入乘坐足迹。");
  }

  function routeLength(route) {
    let metres = 0;
    for (const leg of route.legs) for (let i = 1; i < leg.length; i++)
      metres += L.latLng(leg[i - 1]).distanceTo(L.latLng(leg[i]));
    return metres;
  }

  // 同径路只画一次：按往返坐标归并，次数用于加深颜色；开关只影响配色。
  const heatKey = "railway-atlas-footprint-heat";
  const heatEnabled = () => readStored(heatKey, true) !== false;
  function routeKey(legs) {
    const text = pts => pts.map(([lat,lon]) => `${lat.toFixed(4)},${lon.toFixed(4)}`).join(";");
    const forward = legs.map(text).join("|");
    const backward = legs.map(leg => text([...leg].reverse())).reverse().join("|");
    return forward < backward ? forward : backward;
  }
  function mergeRoutes(list) {
    const groups = new Map();
    for (const item of list) {
      const key = routeKey(item.legs), group = groups.get(key);
      if (group) { group.items.push(item); group.length = Math.max(group.length, item.length || 0); }
      else groups.set(key, {legs:item.legs, length:item.length || 0, items:[item]});
    }
    return [...groups.values()];
  }
  function deepen(hex, count) {
    if (!/^#[0-9a-f]{6}$/i.test(hex) || count < 2) return hex;
    const factor = Math.max(.52, 1 - .13 * (count - 1));
    return "#" + [1,3,5].map(i => Math.round(parseInt(hex.slice(i,i+2),16) * factor).toString(16).padStart(2,"0")).join("");
  }
  function groupTip(group) {
    const items = group.items, first = items[0];
    if (items.length === 1) return `${first.date} · ${first.train} · ${first.from} → ${first.to} · ${Math.round((first.length || 0) / 1000)} km`;
    const trains = [...new Set(items.map(item => item.train).filter(Boolean))];
    return `${items.length} 次 · ${first.from} ⇄ ${first.to}${trains.length ? ` · ${trains.slice(0,6).join("、")}${trains.length > 6 ? " 等" : ""}` : ""}`;
  }

  function initFootprintMap() {
    if (!miniMap) {
      miniMap = L.map($("footprintMap"), {attributionControl:false, scrollWheelZoom:false})
        .setView([34, 106], 3);
      routeLayer = L.layerGroup().addTo(miniMap);
      // All reference geometry is bundled. Opening a personal map does not request base tiles.
      fetch("./station-directory/card-geography.json").then(r => r.json()).then(data => {
        for (const coast of data.coastLines) {
          L.polyline(coast.points, {color:"#929b8c",weight:1,interactive:false})
            .addTo(miniMap).bringToBack();
        }
      }).catch(() => {});
    }
    miniMap.invalidateSize({pan:false});
    routeLayer.clearLayers();
  }

  async function refreshPassport() {
    const version = ++footprintVersion;
    if (!$("footprintPanel")?.open || $("footprintPanel").closest("section").hidden) return;
    initFootprintMap();
    const kind = $("footprintKind").value;
    const history = readStored(activityKey, []);
    const records = kind === "travelled" ? state.journeys.filter(item => item.status === kind && personalPassenger(item))
      : (Array.isArray(history) ? history.filter(item => item.kind === kind) : []);
    const bounds = L.latLngBounds([]), stations = new Set(), trains = new Set(), stamps = new Set();
    let distance = 0, longest = null, missing = 0;
    const colour = colours[kind];
    const unresolved=[], historyButton=$("footprintHistory"), historyOutput=$("footprintHistoryResult");
    historyButton.hidden=true; historyOutput.replaceChildren();
    $("footprintStats").textContent = `正在核对 ${records.length} 条区间…`;
    drawnRoutes = []; drawnKind = kind;
    if ($("footprintOnMap")) $("footprintOnMap").disabled = true;
    $("footprintStamps").replaceChildren();
    // Small batches avoid opening a national path group for every old entry at once.
    for (let offset = 0; offset < records.length; offset += 8) {
      const batch = records.slice(offset, offset + 8);
      const routes = await Promise.all(batch.map(record => passengerSection(record).catch(() => null)));
      if (version !== footprintVersion) return;
      routes.forEach((route, i) => {
        const entry = batch[i];
        for (const name of [entry.from, entry.to]) if (name) stations.add(name);
        if (entry.train) trains.add(entry.train);
        if (!route) { missing++; unresolved.push(entry); return; }
        const length = routeLength(route);
        distance += length;
        if (!longest || length > longest.length) longest = {length, train:entry.train};
        drawnRoutes.push({legs:route.legs, train:entry.train, date:entry.date, from:entry.from, to:entry.to, length});
        for (const stop of route.stops) stations.add(stop.name);
        if (length >= 1e6) stamps.add("千公里旅程");
        if (Math.floor(route.stops[0].departure / 1440) < Math.floor(route.stops.at(-1).arrival / 1440)) stamps.add("跨夜列车");
        for (const edge of route.routing?.edges || []) if (edge.lineName) stamps.add(edge.lineName);
      });
    }
    if (version !== footprintVersion) return;
    const heat = heatEnabled(), miniSeen = new Set();
    for (const group of mergeRoutes(drawnRoutes)) {
      const count = group.items.length, tint = heat ? deepen(colour, count) : colour;
      const line = L.polyline(group.legs, {color:tint, weight:3 + Math.min(2, count - 1), opacity:.82}).addTo(routeLayer);
      line.bindTooltip(groupTip(group));
      bounds.extend(line.getBounds());
      const first = group.items[0];
      for (const [name, point] of [[first.from, group.legs[0][0]], [first.to, group.legs.at(-1).at(-1)]]) {
        if (miniSeen.has(name)) continue;
        miniSeen.add(name);
        const label = document.createElement("span"); label.textContent = name;
        L.circleMarker(point,{radius:4,color:tint,fillOpacity:1}).bindTooltip(label).addTo(routeLayer);
      }
    }
    if (bounds.isValid()) miniMap.fitBounds(bounds.pad(.12), {maxZoom:12,animate:false});
    else miniMap.setView([34,106],3,{animate:false});
    const km = Math.round(distance / 1000);
    const parts = [`${records.length} 条记录`, `${stations.size} 座经停车站`, `已匹配 ${km} km`];
    if (longest) parts.push(`最长 ${longest.train} ${Math.round(longest.length / 1000)} km`);
    if (missing) parts.push(`${missing} 条待补径路`);
    if(kind==="travelled"&&unresolved.length){
      historyButton.hidden=false; historyButton.disabled=false;
      historyButton.onclick=async()=>{
        historyButton.disabled=true;
        try{
          const checked=await DatedCalendar.readPassengerBatch(unresolved,base=>{
            if(version===footprintVersion)historyOutput.textContent=`正在读取 ${base} 调图…`;
          });
          if(version!==footprintVersion)return;
          const confirmed=checked.filter(v=>!v.failed&&v.matches.length===1).length;
          const disputed=checked.filter(v=>!v.failed&&v.matches.length>1).length;
          const failed=checked.filter(v=>v.failed).length;
          historyOutput.textContent=`${confirmed} 条找到当期停站，${disputed} 条有多个时刻，${failed} 条资料未读完，其余 ${checked.length-confirmed-disputed-failed} 条缺匹配时刻。`;
          checked.forEach(({matches,failed},i)=>{
            if(failed||!matches.length)return;
            const ride=unresolved[i], details=document.createElement("details"),label=document.createElement("summary");
            label.textContent=`${ride.date} ${ride.train} · ${ride.from} → ${ride.to}`;
            details.append(label);
            for(const hit of matches){
              const p=document.createElement("p");
              p.textContent=`${hit.base} 调图，${hit.origin} 始发 · ${hit.calls.map(call=>call[0]).join(" → ")}`;
              details.append(p);
            }
            historyOutput.append(details);
          });
        }catch(e){if(version===footprintVersion)historyOutput.textContent=e.message||"历史排图读取失败。";}
        finally{if(version===footprintVersion)historyButton.disabled=false;}
      };
    }
    $("footprintStats").textContent = parts.join(" · ");
    if ($("footprintOnMap")) $("footprintOnMap").disabled = !drawnRoutes.length;
    for (const title of [...stamps, ...trains, ...stations]) {
      const badge = document.createElement("span");
      badge.className = "footprint-stamp"; badge.style.color = colour;
      badge.textContent = `${stampTitles[kind]} · ${title}`;
      $("footprintStamps").append(badge);
    }
  }

  // 把已核对的区间画到主地图：同径路合并为一条，次数越深越显眼；可缩放、可悬停看车次。
  function showOnMainMap(list = drawnRoutes, kind = drawnKind, title = "") {
    if (!list?.length || !state.map) return;
    mainFootprint?.remove();
    mainFootprint = L.layerGroup().addTo(state.map);
    const colour = colours[kind], bounds = L.latLngBounds([]), seen = new Set();
    const groups = mergeRoutes(list), heat = heatEnabled();
    for (const group of groups) {
      const count = group.items.length, tint = heat ? deepen(colour, count) : colour;
      const halo = L.polyline(group.legs, {color:"#ffffff", weight:7, opacity:.55, interactive:false}).addTo(mainFootprint);
      const line = L.polyline(group.legs, {color:tint, weight:4 + Math.min(3, count - 1), opacity:.95, lineCap:"round", lineJoin:"round"}).addTo(mainFootprint);
      line.bindTooltip(groupTip(group), {sticky:true});
      line.on("click", () => state.map.fitBounds(line.getBounds().pad(.15), {maxZoom:12}));
      bounds.extend(halo.getBounds());
      const first = group.items[0];
      for (const [name, point] of [[first.from, group.legs[0][0]], [first.to, group.legs.at(-1).at(-1)]]) {
        if (seen.has(name)) continue;
        seen.add(name);
        const label = document.createElement("span"); label.textContent = name;
        L.circleMarker(point, {radius:5, color:tint, weight:2, fillColor:"#ffffff", fillOpacity:1}).bindTooltip(label).addTo(mainFootprint);
      }
    }
    const km = Math.round(list.reduce((sum, item) => sum + item.length, 0) / 1000);
    const count = groups.length < list.length ? `${groups.length} 条径路 · ${list.length} 程` : `${list.length} 段`;
    $("footprintBarText").textContent = `${title || stampTitles[kind].replace("章", "") + "足迹"} · ${count} · 约 ${km} km`;
    $("footprintBar").hidden = false;
    const phone = matchMedia("(max-width: 900px)").matches;
    if (phone) setWorkspaceOpen(false);
    if (!bounds.isValid()) return;
    // 留出顶栏、提示栏和底部控件；桌面上左侧面板开着时也避开它。
    const map = state.map.getContainer().getBoundingClientRect();
    const rail = document.querySelector(".app-shell.workspace-open .left-rail")?.getBoundingClientRect();
    const left = !phone && rail && rail.right > map.left && rail.left < map.left + 40 ? rail.right - map.left + 24 : 28;
    requestAnimationFrame(() => state.map.fitBounds(bounds, {paddingTopLeft:[left, 112], paddingBottomRight:[28, 120], maxZoom:11}));
  }
  function clearMainMap() {
    mainFootprint?.remove(); mainFootprint = undefined;
    $("footprintBar").hidden = true;
  }

  function rideURL(record, trip) {
    const hash = new URLSearchParams({ride:"1",train:record.train,day:record.date,from:record.from,to:record.to});
    if (record.departure) hash.set("depart",record.departure);
    if (trip && /^[a-zA-Z0-9]{12}$/.test(trip)) hash.set("trip",trip);
    return publicSite + "#" + hash;
  }
  function readRide(hash) {
    if (hash.length > 2400) throw Error("路线分享链接过长。");
    const p = new URLSearchParams(hash.replace(/^#/,""));
    if (p.get("ride") !== "1") return null;
    const train = p.get("train"), date = p.get("day"), from = p.get("from"), to = p.get("to");
    const trip = p.get("trip") || undefined, departure = p.get("depart") || "";
    if (!/^[A-Z0-9/]{1,40}$/i.test(train || "") || !/^\d{4}-\d{2}-\d{2}$/.test(date || "") ||
      StationCatalog.day(date,0) !== date || ![from,to].every(s => s?.trim() && s.length <= 80) ||
      (trip && !/^[A-Z0-9]{12}$/i.test(trip)) || (departure && !/^([01]\d|2[0-3]):[0-5]\d$/.test(departure)))
      throw Error("链接中的车次、日期或区间无效。");
    return {train,date,from,to,trip,departure,boarding:true};
  }
  function resetShare() {
    shareVersion++;
    sharedLink = "";
    $("rideShareResult").hidden = true;
    $("printRideQR").checked = false;
    $("rideShareLink").removeAttribute("href");
    if ($("rideSharePreview")) $("rideSharePreview").textContent = "";
    $("cardExportStatus").textContent = "";
  }
  const qrMatrices = new WeakMap(), printedCodes = new WeakMap();
  function drawQR(text, canvas = document.createElement("canvas")) {
    const code = qrcode(0, "M");
    // The bundled QR library's default byte reader takes one byte per character.
    code.addData(Array.from(new TextEncoder().encode(text), byte => String.fromCharCode(byte)).join(""), "Byte");
    code.make();
    qrMatrices.set(canvas, code);
    const modules = code.getModuleCount(), scale = Math.floor(360 / (modules + 8));
    canvas.width = canvas.height = (modules + 8) * scale;
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = "#fff"; ctx.fillRect(0,0,canvas.width,canvas.height); ctx.fillStyle = "#111";
    for (let y = 0; y < modules; y++) for (let x = 0; x < modules; x++)
      if (code.isDark(y,x)) ctx.fillRect((x+4)*scale,(y+4)*scale,scale,scale);
    return canvas;
  }
  function printQR(ctx, qr, x, y, size) {
    ctx.save();
    ctx.imageSmoothingEnabled = false;
    ctx.drawImage(qr, x, y, size, size);
    ctx.restore();
    const transform = ctx.getTransform();
    printedCodes.set(ctx.canvas, {code:qrMatrices.get(qr), x:(x*transform.a+transform.e)/ctx.canvas.width,
      top:(y*transform.d+transform.f)/ctx.canvas.height, width:size*transform.a/ctx.canvas.width,
      height:size*transform.d/ctx.canvas.height});
  }
  // Encode the QR's original module grid once. PDF viewers then sample it at
  // their actual print resolution, independently of the preview bitmap.
  function pdfQR(mark, frame) {
    if (!mark?.code) return "";
    const count = mark.code.getModuleCount(), side = count + 8;
    const data = new Uint8Array(Math.ceil(side/8)*side).fill(255);
    for (let y=0; y<count; y++) for (let x=0; x<count; x++) {
      if (mark.code.isDark(y,x)) data[(y+4)*Math.ceil(side/8)+((x+4)>>3)] &= ~(128>>((x+4)&7));
    }
    const hex = Array.from(data, byte => byte.toString(16).padStart(2,"0")).join("");
    const [x,y,w,h] = frame;
    return `q\n${mark.width*w} 0 0 ${mark.height*h} ${x+mark.x*w} ${y+(1-mark.top-mark.height)*h} cm\n`
      + `BI /W ${side} /H ${side} /BPC 1 /CS /G /I false /F /AHx ID\n${hex}>\nEI\nQ\n`;
  }
  async function verifiedRideURL(route) {
    const entry = recordedSection(route);
    if (!route?.geometryAvailable || !entry) throw Error("请先匹配实际乘车区间。");
    const verified = await RailPaths.find({train:entry.train,date:entry.date,from:entry.from,to:entry.to,
      departure:entry.departure,trip:route.trip,boarding:true});
    const pub = recordedSection(verified);
    if (!pub || !verified.indexed || !verified.publicTrain || !verified.trip || !verified.geometryAvailable ||
        verified.stops.length !== route.stops.length || !verified.stops.every((s,i) =>
          s.name === route.stops[i].name && s.arrival === route.stops[i].arrival && s.departure === route.stops[i].departure))
      throw Error("这个区间与公开排图不符，不能生成公开链接。");
    return rideURL({...pub,train:verified.publicTrain},verified.trip);
  }
  async function share() {
    resetShare();
    const serial = shareVersion, route = cardRoute;
    if (!route?.geometryAvailable) return showToast("请先匹配实际乘车区间。");
    const entry = recordedSection(route);
    if (!entry) return;
    try {
      const url = await verifiedRideURL(route);
      if (serial !== shareVersion) return;
      sharedLink = url;
      $("rideShareLink").href = sharedLink;
      $("rideShareResult").hidden = false;
      const publicRide = readRide(new URL(url).hash);
      if ($("rideSharePreview")) $("rideSharePreview").textContent = `${publicRide.date} · ${publicRide.train} · ${publicRide.from} ${publicRide.departure} → ${publicRide.to}`;
      try {
        drawQR(sharedLink, $("rideShareQR"));
        $("rideShareQR").hidden = $("saveRideShare").disabled = $("printRideQR").disabled = false;
      } catch {
        $("rideShareQR").hidden = $("saveRideShare").disabled = $("printRideQR").disabled = true;
        $("cardExportStatus").textContent = "二维码没有生成，仍可分享或复制公开链接。";
      }
    } catch (err) { if (serial === shareVersion) $("cardExportStatus").textContent = err.message; }
  }
  async function openSharedRide() {
    const id = ++openVersion, request = journeyRequest;
    if (location.hash.startsWith("#atlas=")) {
      const query = new URLSearchParams(location.hash.slice(1)), name = query.get("name");
      if (!name || name.length > 100) return;
      if (query.get("atlas") === "station" && StationPanel.national.stations.has(name)) showStationBoard(name);
      else if (query.get("atlas") === "line") showPublicLine(name);
      else showToast("本版资料尚未收录这个站点。");
      return;
    }
    if (!location.hash.startsWith("#ride=")) return;
    try {
      const query = readRide(location.hash);
      if (!query) return;
      const section = await RailPaths.find(query);
      if (!section.indexed || !section.publicTrain) throw Error("没有可核对的公开班次。");
      const full = await RailPaths.find({train:section.publicTrain,date:section.serviceDate,trip:section.trip});
      if (openVersion !== id || journeyRequest !== request) return;
      const from = full.stops.findIndex(s => s.name === query.from && s.departure === section.stops[0].departure);
      const to = from + section.stops.length - 1;
      if (from < 0 || full.stops[to]?.name !== query.to) throw Error("分享区间与排图不符。");
      const checked = recordedSection(section);
      if (checked) {
        const canonical = new URL(rideURL({...checked,train:section.publicTrain},section.trip)).hash;
        if (location.hash !== canonical) history.replaceState(history.state,"",canonical);
      }
      displayTimetableJourney(full,{from,to});
      revealJourneyMapOnPhone();
    } catch (err) { if (openVersion === id && journeyRequest === request) showToast(err.message); }
  }

  function publicLine(name) {
    const matches = (globalThis.atlasRailDirectory?.lines || []).filter(([title])=>title === name);
    if (matches.length === 1) return matches[0][1];
    const originals = globalThis.atlasGeoGV;
    if (!originals) return null;
    const ids = new Set();
    for (const station of Object.values(originals.stations)) for (const [title,id] of station.lines || [])
      if (title === name) ids.add(id);
    return ids.size === 1 ? originals.lines[[...ids][0]] : null;
  }
  function stationSequence(line) {
    const list = document.createElement("ol"); list.className="rail-sequence";
    for (const [station,km] of line) {
      const row=document.createElement("li"), select=document.createElement("button");
      select.textContent=station;select.onclick=()=>showStationBoard(station);row.append(select);
      if (km != null && km !== "") row.append(document.createTextNode(` ${km} km`));
      list.append(row);
    }
    return list;
  }
  function showPublicLine(name) {
    const line = publicLine(name);
    if (!line) return showToast("本版资料尚未收录这条线路。");
    const names = line.map(row=>row[0]), points = names.map(n=>[n,StationMapBoard.coordinate(n)]).filter(([,p])=>p);
    if (state.playbackVisible) closeJourney();
    $("infoPanel").hidden=false; $("infoTitle").textContent=name;
    $("infoContent").replaceChildren(stationSequence(line));
    if (matchMedia("(max-width: 900px)").matches) setWorkspaceOpen(false);
    void LineFocus.directory(name,points,names,true);
  }
  function copyPlace(type,name) {
    const exists = type === "line" ? publicLine(name) : StationPanel.national.stations.has(name);
    if (!exists) return showToast("这项资料仅在本机可见。");
    const query=new URLSearchParams({atlas:type,name});
    return copyToClipboard(publicSite+"#"+query,"已复制地图链接。");
  }

  // Single-image PDF. Byte offsets include the binary image stream.
  function pdf(image, page, frame, pixels, filter = "/DCTDecode", mark) {
    const enc = new TextEncoder(), chunks = [], offsets = [0];
    let length = 0;
    function add(value) { const bytes = typeof value === "string" ? enc.encode(value) : value; chunks.push(bytes); length += bytes.length; }
    function object(id, body) { offsets[id] = length; add(`${id} 0 obj\n`); for (const part of body) add(part); add("\nendobj\n"); }
    add("%PDF-1.4\n");
    object(1,["<</Type /Catalog /Pages 2 0 R>>"]);
    object(2,["<</Type /Pages /Kids [3 0 R] /Count 1>>"]);
    object(3,[`<</Type /Page /Parent 2 0 R /MediaBox [0 0 ${page.join(" ")}] /Resources <</XObject <</Card 4 0 R>>>> /Contents 5 0 R>>`]);
    object(4,[`<</Type /XObject /Subtype /Image /Width ${pixels[0]} /Height ${pixels[1]} /ColorSpace /DeviceRGB /BitsPerComponent 8 ${filter ? "/Filter "+filter : ""} /Length ${image.length}>>\nstream\n`,image,"\nendstream"]);
    const [x,y,w,h] = frame, commands = `q\n${w} 0 0 ${h} ${x} ${y} cm\n/Card Do\nQ\n` + pdfQR(mark,frame);
    object(5,[`<</Length ${commands.length}>>\nstream\n`,commands,"endstream"]);
    const xref = length;
    add(`xref\n0 6\n0000000000 65535 f \n${offsets.slice(1).map(n => String(n).padStart(10,"0")+" 00000 n \n").join("")}trailer\n<</Size 6 /Root 1 0 R>>\nstartxref\n${xref}\n%%EOF\n`);
    return new Blob(chunks,{type:"application/pdf"});
  }
  function imageBlob(canvas,type="image/png") {
    return new Promise((resolve,reject) => canvas.toBlob(b => b ? resolve(b) : reject(Error("图片编码失败。")),type,.98));
  }
  async function pdfImage(canvas) {
    const rgba = canvas.getContext("2d").getImageData(0,0,canvas.width,canvas.height).data;
    const rgb = new Uint8Array(canvas.width * canvas.height * 3);
    for (let source=0, target=0; source<rgba.length; source+=4) {
      rgb[target++]=rgba[source];
      rgb[target++]=rgba[source+1];
      rgb[target++]=rgba[source+2];
    }
    if (typeof CompressionStream === "function") {
      const stream = new Blob([rgb]).stream().pipeThrough(new CompressionStream("deflate"));
      return {bytes:new Uint8Array(await new Response(stream).arrayBuffer()),filter:"/FlateDecode"};
    }
    return {bytes:rgb,filter:""};
  }
  async function exportFormat() {
    if ($("postcardStyle").value.startsWith("stock-")) await PaperTicket.readyFonts();
    if (!canExportPostcard()) return showToast("请填写行程。路线图样式还需要匹配实际乘车区间。");
    printedCodes.delete($("postcardPreview"));
    drawPostcard();
    const canvas = $("postcardPreview"), format = $("cardExportFormat").value;
    const name = postcardFilename();
    try {
      if (format === "svg") {
        const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${canvas.width}" height="${canvas.height}"><image width="100%" height="100%" href="${canvas.toDataURL()}"/></svg>`;
        downloadFile(name + ".svg",new Blob([svg],{type:"image/svg+xml"}));
      } else if (format === "wallpaper") {
        const wall = document.createElement("canvas"); wall.width=1080; wall.height=1920;
        const ctx=wall.getContext("2d");
        ctx.fillStyle="#e9e5d8";ctx.fillRect(0,0,1080,1920);
        const height=1000*canvas.height/canvas.width;
        ctx.drawImage(canvas,40,(1920-height)/2,1000,height);
        downloadFile(name + ".png",await imageBlob(wall));
      } else {
        const point = 72/25.4, ticket = [85.6*point,54*point];
        const page = format === "a4" ? [210*point,297*point] : ticket;
        const h = ticket[0]*canvas.height/canvas.width;
        const mark = printedCodes.get(canvas);
        const image = await pdfImage(canvas);
        downloadFile(name + ".pdf",
          pdf(image.bytes,page,[(page[0]-ticket[0])/2,(page[1]-h)/2,ticket[0],h],[canvas.width,canvas.height],image.filter,mark));
      }
    } catch (err) { $("cardExportStatus").textContent=err.message; }
  }
  function setup() {
    $("footprintPanel").addEventListener("toggle",refreshPassport);
    $("footprintKind").addEventListener("change",refreshPassport);
    const heat = $("footprintHeat");
    heat.checked = heatEnabled();
    heat.onchange = () => { writeStored(heatKey, heat.checked); refreshPassport(); if (!$("footprintBar").hidden) showOnMainMap(); };
    $("footprintOnMap").onclick=()=>showOnMainMap();
    $("footprintBarClose").onclick=clearMainMap;
    $("footprintBarBack").onclick=()=>{setWorkspaceOpen(true);setWorkspaceView("experiences");setExperiencePage("passport");$("footprintPanel").open=true;};
    $("recordRidden").onclick=saveRide;
    $("routeToCard").onclick=() => {
      const entry=recordedSection(state.route);
      if (!entry) return showToast("请先选择车次和乘车区间。");
      const full = state.routes.find(item => item.id === state.route.id);
      setWorkspaceView("experiences");setWorkspaceOpen(true);fillPostcard(entry,full);
    };
    $("cardMapPreset").onchange=drawPostcard;
    $("cardTrainContext").onchange=drawPostcard;
    const lineShare=document.createElement("button");
    lineShare.type="button";lineShare.className="text-button";lineShare.textContent="复制线路链接";
    lineShare.onclick=()=>copyPlace("line",LineFocus.active?.title);
    $("lineFocusBar").append(lineShare);
    const currentFocus=()=>{lineShare.hidden=!LineFocus.active?.directory;};
    new MutationObserver(currentFocus).observe($("lineFocusName"),{childList:true,subtree:true});
    currentFocus();
    $("printRideQR").onchange=drawPostcard;
    $("fullTicketQR").onchange=drawPostcard;
    $("createRideShare").onclick=share;
    $("exportCardFormat").onclick=exportFormat;
    $("copyRideShare").onclick=() => sharedLink && copyToClipboard(sharedLink,"已复制路线链接。");
    if ($("systemRideShare")) $("systemRideShare").onclick=async() => {
      const url = sharedLink;
      if (!url) return;
      if (!navigator.share) return copyToClipboard(url,"已复制公开链接，可以粘贴到社交平台。");
      try { await navigator.share({title:"铁道漫游 · 公开车次区间",url}); }
      catch (e) { if (e.name !== "AbortError") showToast("这个平台没有打开分享面板，请点「复制公开链接」。"); }
    };
    $("saveRideShare").onclick=async() => { if (sharedLink) downloadFile("铁路区间分享码.png",await imageBlob($("rideShareQR"))); };
    window.addEventListener("hashchange",openSharedRide);
  }
  return {setup,remember,refreshPassport,showOnMainMap,clearMainMap,resetShare,openSharedRide,idFor,rideURL,readRide,verifiedRideURL,pdf,exportFormat,copyPlace,drawQR,printQR,publicLine,stationSequence,mergeRoutes,deepen,heatEnabled};
})();
