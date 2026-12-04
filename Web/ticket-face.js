(function installTicketFace(global) {
  "use strict";

  const WIDTH = 640;
  const HEIGHT = 360;
  const SERIF = '"Noto Serif CJK SC","Songti SC","STSong","SimSun","Noto Serif",serif';
  const SANS = '"Noto Sans CJK SC","PingFang SC","Microsoft YaHei","Heiti SC","Noto Sans",sans-serif';
  const MONO = '"SF Mono","Menlo","Cascadia Mono","Consolas","Liberation Mono",monospace';
  let randomizationSerial = 0;
  const markOptions = ["学","惠","孩","儿","折","优","网","现","支"];
  const defaults = () => PaperTicket.defaultNotices;
  const rawField = (id,fallback="") => element(id)?.value.trim() ?? fallback;
  const paperKind = () => rawField("paperKind","报销凭证");
  const officeStem = raw => String(raw).trim().replace(/(?:自售|站售|售)$/u,"").replace(/站$/u,"").trim();
  const officeLabel = raw => officeStem(raw) ? (raw.trim().endsWith("售") ? raw.trim() : officeStem(raw)+"售") : "";
  const printedOffice = () => {
    return rawField("postcardIssuer") || officeLabel(rawField("paperPrintStation"));
  };
  const saleMarks = ["网","现","支"];
  const numbered = (count, width=2) => Array.from({length: count}, (_, i) => String(i+1).padStart(width,"0"));
  function seatsFor(kind) {
    return PaperTicket.seatOptions(kind);
  }
  function setOptions(id, values) {
    const select = element(id), previous = select.value;
    select.replaceChildren(...values.map(value => new Option(value,value)),new Option("其他（手填）","__other"));
    if (values.includes(previous) || previous === "__other") select.value = previous;
  }
  let applyPrintedImpl = async () => {};
  function updateSaleNote() {
    const note = element("paperSaleNote");
    if (note) note.textContent = globalThis.TicketSaleCode?.describe(rawField("paperMiddleCode")) || "";
  }
  function syncNumbers() {
    const bottom = element("postcardBottomNo"), top = element("postcardTicketNo").value.trim();
    bottom.readOnly = element("linkTicketNumbers").checked;
    if (bottom.readOnly) {
      const station = rawField("paperStationPrefix"), middle = rawField("paperMiddleCode");
      const issueDate = rawField("paperIssueDate") || rawField("postcardDate");
      const dateCode = rawField("paperDateCode") || (/^\d{4}-\d{2}-\d{2}$/.test(issueDate) ? issueDate.slice(5).replace("-", "") : "");
      let error = "";
      if (!/^\d{5}$/.test(station)) error = "打印站代码应为五位数字";
      else if (!/^\d{5}$/.test(middle)) error = "中间代码应为五位数字";
      else if (!/^\d{4}$/.test(dateCode)) error = "请填写有效发售日期或四位日期码";
      else if (!/^[a-z0-9]+$/i.test(top)) error = "上票号应填写英文字母或数字";
      bottom.value = error ? "" : station + middle + dateCode + (rawField("paperSuffix")==="full" ? top : top.slice(-7));
      element("paperSerialStatus").textContent = error;
    } else {
      element("paperSerialStatus").textContent = "";
    }
    element("paperSuffix").disabled=!bottom.readOnly;
  }
  function setupEditor(redraw) {
    const printStation = element("paperPrintStation"), prefix = element("paperStationPrefix");
    const stationHint = element("paperStationHint"), middle = element("paperMiddleCode");
    const choiceKey = "railway-atlas-print-station-choice";
    let stationIndex, lookupRevision = 0;
    const remembered = () => { try { return JSON.parse(localStorage.getItem(choiceKey) || "{}"); } catch { return {}; } };
    function showChoices(name, codes) {
      const picker = element("paperStationChoice");
      if (!picker) return;
      picker.hidden = codes.length < 2;
      picker.replaceChildren(...codes.map(code => new Option(code, code)));
      if (codes.length > 1) picker.value = prefix.value;
      picker.onchange = () => {
        prefix.value = picker.value;
        try { const saved = remembered(); saved[name] = picker.value; localStorage.setItem(choiceKey, JSON.stringify(saved)); } catch {}
        syncNumbers(); redraw();
      };
    }
    async function applyPrintStation() {
      const revision = ++lookupRevision;
      const name = officeStem(printStation.value);
      element("postcardIssuer").placeholder = officeLabel(printStation.value) || "默认随出票站，可自填";
      prefix.value = name ? "" : "00000";
      stationHint.textContent = "";
      showChoices(name, []);
      syncNumbers(); redraw();
      if (!name) return;
      try {
        stationIndex ??= fetch("station-directory/print-station-codes.json").then(async response => {
          if (!response.ok) throw Error(response.status);
          return (await response.json()).stations;
        }).catch(error => { stationIndex = null; throw error; });
        const index = await stationIndex;
        if (revision !== lookupRevision) return;
        const codes = Object.hasOwn(index, name) ? index[name] : [];
        if (codes.length === 1) prefix.value = codes[0];
        else if (codes.length) {
          const saved = remembered()[name];
          prefix.value = codes.includes(saved) ? saved : codes[0];
          stationHint.textContent = `此站名有 ${codes.length} 个站码，可改选。`;
          showChoices(name, codes);
        } else stationHint.textContent = "站码库未收录，请对照原票填写五位站码。";
      } catch {
        if (revision !== lookupRevision) return;
        stationHint.textContent = "站码库未能打开，可手填五位站码。";
      }
      syncNumbers(); redraw();
    }
    printStation.addEventListener("input", () => { printStation.dataset.manual = "1"; void applyPrintStation(); });
    prefix.addEventListener("input", () => { ++lookupRevision; stationHint.textContent = ""; });
    middle.addEventListener("input", () => { middle.dataset.manual = "1"; updateSaleNote(); });
    element("paperUseOrigin").onclick = () => {
      delete printStation.dataset.manual;
      printStation.value = rawField("postcardFrom");
      void applyPrintStation();
    };
    element("paperRerollSale")?.addEventListener("click", () => {
      delete middle.dataset.manual;
      middle.value = TicketSaleCode.generate(`${Date.now()}|${Math.random()}`, {agency: rawField("postcardIssuer").includes("代售")});
      updateSaleNote(); syncNumbers(); redraw();
    });
    // Departure station acts as issuing office and the ride fixes digits 6–10, until the user types their own.
    const followRide = () => {
      const ride = ["postcardFrom","postcardTo","postcardDate","postcardTrain"].map(id => rawField(id)).join("|");
      if (middle.dataset.rideKey !== ride) {
        // 手填的出票站和第 6–10 位只对原行程有效
        if (middle.dataset.rideKey !== undefined) { delete printStation.dataset.manual; delete middle.dataset.manual; }
        middle.dataset.rideKey = ride;
      }
      if (!printStation.dataset.manual && printStation.value !== rawField("postcardFrom")) {
        printStation.value = rawField("postcardFrom");
        void applyPrintStation();
      }
      if (!middle.dataset.manual) {
        const seed = ["postcardFrom","postcardTo","postcardDate","postcardTrain"].map(id => rawField(id)).join("|");
        middle.value = TicketSaleCode.generate(seed, {agency: rawField("postcardIssuer").includes("代售")});
        updateSaleNote(); syncNumbers(); redraw();
      }
    };
    // 原票读出的上、下票号原样使用：拆成站码、售票方式与窗口、结账月日和票号，按手填处理。
    applyPrintedImpl = async (number, serial) => {
      const top = /^[A-Z]\d{6}$/.test(String(number || "").trim().toUpperCase()) ? String(number).trim().toUpperCase() : "";
      const code = String(serial || "").toUpperCase().replace(/\s+/g, "");
      if (top) element("postcardTicketNo").value = top;
      if (!/^\d{14}[A-Z0-9]{7}$/.test(code)) { syncNumbers(); redraw(); return; }
      if (!top) element("postcardTicketNo").value = code.slice(14);
      ++lookupRevision;
      prefix.value = code.slice(0, 5); middle.value = code.slice(5, 10); element("paperDateCode").value = code.slice(10, 14);
      printStation.dataset.manual = "1"; middle.dataset.manual = "1";
      middle.dataset.rideKey = ["postcardFrom","postcardTo","postcardDate","postcardTrain"].map(id => rawField(id)).join("|");
      stationHint.textContent = ""; showChoices("", []);
      element("paperSuffix").value = "tail"; element("linkTicketNumbers").checked = true;
      syncNumbers();
      const bottom = element("postcardBottomNo");
      if (bottom.value !== code) { element("linkTicketNumbers").checked = false; bottom.value = code; bottom.dataset.manualValue = code; syncNumbers(); }
      updateSaleNote(); redraw();
      try {
        stationIndex ??= fetch("station-directory/print-station-codes.json").then(r => r.json()).then(d => d.stations);
        const index = await stationIndex, names = Object.keys(index).filter(name => index[name].includes(code.slice(0, 5)));
        if (names.length === 1 && middle.dataset.manual) {
          printStation.value = names[0];
          element("postcardIssuer").placeholder = officeLabel(names[0]);
          redraw();
        }
      } catch {}
    };
    for (const id of ["postcardFrom","postcardTo","postcardDate","postcardTrain"]) element(id)?.addEventListener("change", followRide);
    element("postcardFrom")?.addEventListener("input", followRide);
    globalThis.addEventListener("railway-ticket-ride", followRide);
    followRide();
    PaperTicket.setupSeatSearch(()=>element("postcardSeatClass").dispatchEvent(new Event("change")));
    PaperTicket.setupFonts(redraw);
    PaperVault.setup(redraw);
    setOptions("postcardCar", numbered(24));
    setOptions("postcardSeat", seatsFor(element("postcardSeatClass").value));
    for (const id of ["postcardSeatClass","postcardCar","postcardSeat"]) {
      element(id).addEventListener("change", () => {
        element(id+"Other").hidden = element(id).value !== "__other";
        if (id === "postcardSeatClass") {
          const seat = element("postcardSeat");
          setOptions(seat.id, seatsFor(inputValue([id])));
          if (!seatsFor(inputValue([id])).includes(seat.value)) seat.value=seatsFor(inputValue([id]))[0];
          element(seat.id+"Other").hidden = seat.value !== "__other";
        }
        redraw();
      });
    }
    const marks = element("postcardMarks");
    for (const value of markOptions) {
      const label = document.createElement("label"), check = document.createElement("input");
      check.type = "checkbox"; check.value = value;
      label.append(check,value); marks.append(label);
    }
    marks.addEventListener("change", redraw);
    function updateKind(reset) {
      const kind=paperKind(), usage=element("postcardUsage");
      if(reset) usage.value=({"乘车票":"限乘当日当次车","报销凭证":"仅供报销使用","退票费凭证":"退票费"})[kind] || "blank";
      marks.querySelectorAll("input").forEach(input=>{
        input.disabled=saleMarks.includes(input.value) && !PaperTicket.travelKind(kind);
        input.parentElement.hidden=input.disabled;
      });
      const through = element("paperThroughFields");
      if (through) through.hidden = kind !== "通票";
    }
    updateKind(false);
    element("paperKind").onchange=()=>{updateKind(true);redraw();};
    element("postcardStyle").addEventListener("change",()=>{
      const style=rawField("postcardStyle");
      if (style.startsWith("stock-")) {
        element("paperKind").value=style==="stock-receipt"?"报销凭证":"乘车票";
        updateKind(true);
      }
    });
    element("postcardUsage").addEventListener("change",()=>{
      const kind=({"仅供报销使用":"报销凭证","限乘当日当次车":"乘车票","退票费":"退票费凭证"})[rawField("postcardUsage")];
      if(kind) element("paperKind").value=kind;
      updateKind(false);
    });
    element("paperNoticePreset").onchange=()=>{
      const preset=rawField("paperNoticePreset"), lines=PaperTicket.notices[preset];
      if(lines){[element("postcardNotice").value,element("postcardNotice2").value]=lines;element("paperFrame").checked=preset!=="ferry";}
      redraw();
    };
    for(const id of ["postcardNotice","postcardNotice2"]) element(id).addEventListener("input",()=>{element("paperNoticePreset").value="custom";});
    for(const id of ["paperSide","paperNamed","paperDocument","paperRegion","paperBackText","paperFrame","paperStripe","paperStationPrefix","paperMiddleCode","paperIssueDate","paperDateCode","paperSuffix","postcardDate"]) {
      element(id).addEventListener("input",()=>{ syncNumbers(); redraw(); });
      element(id).addEventListener("change",()=>{ syncNumbers(); redraw(); });
    }
    const bottom = element("postcardBottomNo");
    syncNumbers();
    bottom.addEventListener("input", () => {
      if (!bottom.readOnly) bottom.dataset.manualValue = bottom.value;
    });
    element("linkTicketNumbers").addEventListener("change", () => {
      if (element("linkTicketNumbers").checked) bottom.dataset.manualValue = bottom.value;
      else bottom.value = bottom.dataset.manualValue ?? bottom.value;
      syncNumbers(); redraw();
    });
    element("postcardTicketNo").addEventListener("input", syncNumbers);
    element("postcardTicketNo").addEventListener("change", syncNumbers);
    for (const id of ["postcardGroupNo","postcardPurpose","postcardVisa","postcardAcceleration","postcardVia",
      "postcardFinalStation","postcardValidity","postcardInvoiceNo","postcardInvoiceDate",
      "postcardBuyer","postcardBuyerTaxId","postcardOriginalInvoiceNo","postcardInvoiceNote"]) {
      element(id)?.addEventListener("input", redraw);
    }
  }

  const PALETTES = {
    red: { paper: "#f3d6d0", ink: "#2f2424", accent: "#a52d3b", pale: "#fff6f2", strip: "#d75a65" },
    blue: { paper: "#d8edf2", ink: "#172c34", accent: "#16758d", pale: "#f5ffff", strip: "#76c6d0" },
    "red-replica": { paper: "#f0d2cc", ink: "#2a2222", accent: "#b22f3e", pale: "#fff8f4", strip: "#d66b73" },
    "blue-replica": { paper: "#d6edf1", ink: "#172b35", accent: "#126f87", pale: "#f6ffff", strip: "#68bec9" },
    map: { paper: "#e7eee9", ink: "#1f302e", accent: "#237b70", pale: "#f7fbf5", strip: "#9dc3a4" },
    paper: { paper: "#efc4b9", ink: "#351c1e", accent: "#8d2734", pale: "#fff1e8", strip: "#c7615d" },
    magnetic: { paper: "#c5e0ed", ink: "#192d38", accent: "#315d78", pale: "#f5fbff", strip: "#2f4f65" },
    voucher: { paper: "#e5ebeb", ink: "#273437", accent: "#52757b", pale: "#f8fbf9", strip: "#8bbdc1" },
    "voucher-replica": { paper: "#e1eceb", ink: "#273336", accent: "#3d7379", pale: "#f7fbfa", strip: "#84c4c1" },
    night: { paper: "#182c3b", ink: "#f7ebcf", accent: "#ffc36f", pale: "#263f50", strip: "#0e1e2b" },
    ink: { paper: "#f1eee7", ink: "#242522", accent: "#454842", pale: "#fffdf6", strip: "#b7b6ac" }
  };

  const STYLE_ALIASES = {
    red: "red",
    "red-compact": "red",
    blue: "blue",
    "blue-voucher": "blue",
    "red-replica": "red-replica",
    "blue-replica": "blue-replica",
    "stock-blue": "blue-replica",
    "stock-receipt": "blue-replica",
    "stock-red": "red-replica",
    map: "map",
    "route-map": "map",
    paper: "paper",
    "paper-retro": "paper",
    "paper-stub": "paper",
    magnetic: "magnetic",
    "magnetic-modern": "magnetic",
    voucher: "voucher",
    "electronic-voucher": "voucher",
    "electronic-voucher-receipt": "voucher",
    "voucher-replica": "voucher-replica",
    "map-stops": "map",
    night: "night",
    "night-express": "night",
    ink: "ink",
    "ink-line": "ink"
  };

  function element(id) {
    return global.document?.getElementById(id) || null;
  }

  function inputValue(ids, fallback = "") {
    for (const id of ids) {
      const field = element(id);
      if (!field) continue;
      const raw = field.value === "__other" ? element(id+"Other")?.value : field.value ?? field.textContent;
      const value = String(raw ?? "").trim();
      if (value) return value;
    }
    return fallback;
  }

  function valueFromJourney(journey, keys, fallback = "") {
    for (const key of keys) {
      const value = journey?.[key];
      if (value != null && String(value).trim()) return String(value).trim();
    }
    return fallback;
  }

  function hashSeed(value) {
    let hash = 2166136261;
    for (const character of String(value)) {
      hash ^= character.charCodeAt(0);
      hash = Math.imul(hash, 16777619);
    }
    return hash >>> 0;
  }

  function random(seed) {
    let state = hashSeed(seed);
    return () => {
      state += 0x6D2B79F5;
      let result = state;
      result = Math.imul(result ^ result >>> 15, result | 1);
      result ^= result + Math.imul(result ^ result >>> 7, result | 61);
      return ((result ^ result >>> 14) >>> 0) / 4294967296;
    };
  }

  function randomDigits(next, length) {
    return Array.from({ length }, () => Math.floor(next() * 10)).join("");
  }

  function normalizeStyle(style) {
    return STYLE_ALIASES[String(style || "").trim()] || "red";
  }

  function stationName(value, fallback) {
    const name = String(value || fallback || "—").trim();
    return name.endsWith("站") ? name : `${name}站`;
  }

  const COMMON_STATION_LATIN = {
    北京: "Beijing",
    上海: "Shanghai",
    广州: "Guangzhou",
    深圳: "Shenzhen",
    天津: "Tianjin",
    重庆: "Chongqing",
    西安: "Xi'an",
    成都: "Chengdu",
    武汉: "Wuhan",
    南京: "Nanjing",
    杭州: "Hangzhou",
    郑州: "Zhengzhou",
    石家庄: "Shijiazhuang",
    太原: "Taiyuan",
    济南: "Jinan",
    合肥: "Hefei",
    南昌: "Nanchang",
    福州: "Fuzhou",
    厦门: "Xiamen",
    长沙: "Changsha",
    昆明: "Kunming",
    贵阳: "Guiyang",
    兰州: "Lanzhou",
    乌鲁木齐: "Urumqi",
    沈阳: "Shenyang",
    长春: "Changchun",
    哈尔滨: "Harbin",
    呼和浩特: "Hohhot",
    海口: "Haikou",
    珠海: "Zhuhai",
    汕头: "Shantou",
    宁波: "Ningbo",
    苏州: "Suzhou",
    无锡: "Wuxi",
    徐州: "Xuzhou",
    洛阳: "Luoyang",
    开封: "Kaifeng",
    桂林: "Guilin",
    拉萨: "Lhasa",
    香港: "Hong Kong"
  };

  function latinStation(value) {
    const raw = String(value || "").trim().replace(/站$/, "");
    return COMMON_STATION_LATIN[raw] || global.atlasStationTransliterations?.[raw] || "";
  }

  function formatDate(value) {
    const match = String(value || "").match(/^(\d{4})-(\d{2})-(\d{2})$/);
    return match ? `${match[1]}年${match[2]}月${match[3]}日` : (value || "乘车日期　—");
  }

  function formatMinutes(value) {
    if (value == null || String(value).trim() === "") return "";
    const minutes = Number(value);
    if (!Number.isFinite(minutes)) return "";
    const day = Math.floor(minutes / 1440);
    const minute = ((minutes % 1440) + 1440) % 1440;
    return `${String(Math.floor(minute / 60)).padStart(2, "0")}:${String(minute % 60).padStart(2, "0")}${day ? ` +${day}日` : ""}`;
  }

  function sampleNumber(value, fallback) {
    const raw = String(value || fallback || "").trim();
    if (!raw) return "SAMPLE";
    if (/^(?:SAMPLE|MEMORIAL|纪念)(?:[-_：: ]|$)/i.test(raw)) return raw;
    return `SAMPLE-${raw.replace(/\s+/g, "-")}`;
  }

  const maskedIdentity = value => PaperTicket.mask(value,rawField("paperDocument"));

  function routeName(journey, data) {
    const explicit = inputValue(["postcardRoute", "postcardPath"], "");
    if (explicit) return explicit;
    const journeyRoute = valueFromJourney(journey, ["route", "path", "routeName"], "");
    if (journeyRoute) return journeyRoute;
    const edges = journey?.routing?.edges || [];
    const names = [...new Set(edges.map(edge => edge?.lineName).filter(Boolean))];
    if (names.length) return names.join(" · ");
    const stops = journey?.stops?.map(stop => stop?.name).filter(Boolean) || [];
    if (stops.length > 2) return `${stops[0]} · ${stops[Math.floor(stops.length / 2)]} · ${stops.at(-1)}`;
    return `${data.from} → ${data.to}`;
  }

  function resolveData(journey, options = {}) {
    const source = [
      inputValue(["postcardTrain"]),
      inputValue(["postcardFrom"]),
      inputValue(["postcardTo"]),
      inputValue(["postcardDate"])
    ].join("|");
    const generatedFields = options.generateFields || new Set();
    const read = (ids, fallback) =>
      generatedFields.size && ids.some(id => generatedFields.has(id))
        ? fallback
        : inputValue(ids, fallback);
    const from = inputValue(
      ["postcardFrom"],
      valueFromJourney(journey, ["from"], journey?.stops?.[0]?.name || "出发")
    );
    const to = inputValue(
      ["postcardTo"],
      valueFromJourney(journey, ["to"], journey?.stops?.at(-1)?.name || "到达")
    );
    const train = inputValue(
      ["postcardTrain"],
      valueFromJourney(journey, ["train", "service"], "车次")
    ).toUpperCase();
    const date = inputValue(
      ["postcardDate"],
      valueFromJourney(journey, ["date", "serviceDate"], "")
    );
    const departure = inputValue(
      ["postcardDeparture", "postcardStartTime"],
      valueFromJourney(journey, ["departureTime", "departure"], formatMinutes(journey?.stops?.[0]?.departure))
    );
    const arrival = inputValue(
      ["postcardArrival", "postcardEndTime"],
      valueFromJourney(
        journey,
        ["arrivalTime", "arrival"],
        formatMinutes(journey?.stops?.at(-1)?.arrival ?? journey?.stops?.at(-1)?.departure)
      )
    );
    const fromLatin = inputValue(
      ["postcardFromLatin"],
      valueFromJourney(journey, ["fromLatin", "fromPinyin", "originLatin"], latinStation(from) || "ORIGIN")
    );
    const toLatin = inputValue(
      ["postcardToLatin"],
      valueFromJourney(journey, ["toLatin", "toPinyin", "destinationLatin"], latinStation(to) || "DESTINATION")
    );
    const generated = random(`${source}|${from}|${to}|${date}|${options.randomSeed || ""}`);
    const passenger = read(
      ["postcardPassenger", "postcardName"],
      valueFromJourney(journey, ["passenger", "name"], `旅客${String(Math.floor(generated() * 90) + 10)}`)
    );
    const ticketNo = sampleNumber(read(
      ["postcardTicketNo", "postcardTicketNumber"],
      valueFromJourney(journey, ["ticketNo", "ticketNumber"], `SAMPLE-${randomDigits(generated, 8)}`)
    ), `SAMPLE-${randomDigits(generated, 8)}`);
    const idNo = read(
      ["postcardIdNo", "postcardIdentity"],
      valueFromJourney(journey, ["idNo", "identity"], `SAMPLE-ID-${randomDigits(generated, 6)}`)
    );
    const price = read(
      ["postcardPrice", "postcardFare"],
      valueFromJourney(journey, ["price", "fare"], String(Math.round(35 + generated() * 665)))
    );
    const car = read(
      ["postcardCar", "postcardCarriage"],
      valueFromJourney(journey, ["car", "carriage"], String(Math.floor(generated() * 8) + 1).padStart(2, "0"))
    );
    const seat = read(
      ["postcardSeat"],
      valueFromJourney(
        journey,
        ["seat"],
        `${String(Math.floor(generated() * 16) + 1).padStart(2, "0")}${String.fromCharCode(65 + Math.floor(generated() * 5))}`
      )
    );
    const seatClass = read(
      ["postcardSeatClass", "postcardClass"],
      valueFromJourney(journey, ["seatClass", "className"], ["二等座", "一等座", "硬卧"][Math.floor(generated() * 3)])
    );
    const notice = read(
      ["postcardNotice"],
      valueFromJourney(journey, ["notice"], defaults()[0])
    );
    const notice2 = read(
      ["postcardNotice2"],
      valueFromJourney(journey, ["notice2", "secondaryNotice"], "二维码、验证码及官方凭证编号未生成")
    );
    const gate = read(
      ["postcardGate"],
      valueFromJourney(journey, ["gate", "checkIn", "checkin"], "检票：样张")
    );
    const marks = Array.from(element("postcardMarks")?.querySelectorAll("input:checked:not(:disabled)") || [], input => input.value);
    const customMark = inputValue(
      ["postcardMark"],
      element("postcardMarks") ? "" : valueFromJourney(journey, ["mark","ticketMark"])
    );
    const mark = marks.join("") + customMark;
    const issuer = read(
      ["postcardIssuer"],
      valueFromJourney(journey, ["issuer", "seller", "ticketOffice"], "铁路图鉴 · 纪念样张")
    );
    const bottomNo = sampleNumber(read(
      ["postcardBottomNo", "postcardDocumentNo"],
      valueFromJourney(journey, ["bottomNo", "documentNo"], `SAMPLE-${randomDigits(generated, 10)}`)
    ), `SAMPLE-${randomDigits(generated, 10)}`);
    const watermarkField = element("postcardWatermark") || element("postcardMemorial");
    const savedWatermark = watermarkField ? watermarkField.value.trim() : valueFromJourney(journey, ["watermark", "memorial"]);
    // Older drafts stored the generated default along with user-entered text.
    const watermark = /^(纪念图\s*\/\s*SAMPLE|纪念样张[\s·]*不可乘车或报销)$/u.test(savedWatermark) ? "" : savedWatermark;
    const caption = inputValue(
      ["postcardCaption"],
      valueFromJourney(journey, ["note"], "山川迢迢，来日方长。")
    );
    const stops = journey?.stops?.map(stop => stop?.name).filter(Boolean) || [];
    const profile = options.usePassenger === false ? undefined : global.PaperVault?.forReceipt();
    const groupNo = rawField("postcardGroupNo");
    const purpose = rawField("postcardPurpose");
    const visa = rawField("postcardVisa");
    const acceleration = rawField("postcardAcceleration");
    const via = rawField("postcardVia");
    const finalStation = rawField("postcardFinalStation");
    const validity = rawField("postcardValidity");
    const invoiceInput = rawField("postcardInvoiceNo").replace(/\s+/g,"");
    const invoiceDateRaw = rawField("postcardInvoiceDate") || date;
    const invoiceNo = /^\d{20}$/.test(invoiceInput) ? invoiceInput :
      (/^\d{4}$/.test(invoiceDateRaw.slice(0,4)) ? invoiceDateRaw.slice(2,4) : "25") +
      (/^\d{5}$/.test(rawField("paperStationPrefix")) && rawField("paperStationPrefix")!=="00000" ? rawField("paperStationPrefix").slice(0,2) : "11") +
      "1" + randomDigits(random(`发票|${invoiceInput}|${ticketNo}|${bottomNo}|${date}`),15);
    const invoiceDateText = formatDate(invoiceDateRaw);
    const electronicTicketNo = "E" + randomDigits(random(`电子客票|${invoiceNo}|${bottomNo}`),20);
    const gross = Number(String(price).replace(/[^\d.]/g,""));
    const invoiceNet = Number.isFinite(gross) ? (gross / 1.09).toFixed(2) : "";
    const invoiceTax = Number.isFinite(gross) ? (gross - gross / 1.09).toFixed(2) : "";
    const buyer = rawField("postcardBuyer","") || "个人";
    const buyerTaxId = rawField("postcardBuyerTaxId");
    const originalInvoiceNo = rawField("postcardOriginalInvoiceNo");
    const invoiceNote = rawField("postcardInvoiceNote","") || "本样张仅作旅程收藏，不是铁路电子发票，不能用于报销。";
    return {
      from,
      to,
      fromTicket: stationName(from, "出发"),
      toTicket: stationName(to, "到达"),
      train,
      date,
      dateText: formatDate(date),
      departure,
      arrival,
      fromLatin,
      toLatin,
      passenger: element("paperNamed")?.checked === false ? "" : profile?.name ?? rawField("postcardPassenger",passenger),
      ticketNo,
      idNo,
      idNoDisplay: element("paperNamed")?.checked === false ? "" : profile?.masked ?? maskedIdentity(rawField("postcardIdNo",idNo)),
      profileDocument: profile?.document,
      price: (rawField("postcardStyle").startsWith("stock-") ? rawField("postcardPrice", price) : price)
        .replace(/^¥\s*/, "").trim().replace(/^(\d+)(?:\.0*)?$/, "$1.0"),
      car,
      seat,
      seatClass,
      gate:rawField("postcardGate",gate),
      mark,
      marks, customMark,
      issuer,
      notice,
      notice2,
      bottomNo,
      groupNo,
      purpose,
      visa,
      acceleration,
      via,
      finalStation,
      validity,
      invoiceNo,
      invoiceDateText,
      invoiceDateRaw,
      electronicTicketNo,
      invoiceNet,
      invoiceTax,
      buyer,
      buyerTaxId,
      originalInvoiceNo,
      invoiceNote,
      watermark,
      caption,
      route: routeName(journey, { from, to }),
      stops
    };
  }

  function setFont(ctx, size, family, weight = 400) {
    ctx.font = `${weight} ${size}px ${family}`;
  }

  function fitSize(ctx, value, maxWidth, size, family, weight = 400, minimum = 8) {
    let current = size;
    while (current > minimum) {
      setFont(ctx, current, family, weight);
      if (ctx.measureText(String(value)).width <= maxWidth) return current;
      current -= 0.5;
    }
    setFont(ctx, minimum, family, weight);
    return minimum;
  }

  function text(ctx, value, x, y, size, options = {}) {
    const {
      family = SANS,
      weight = 400,
      align = "left",
      colour = "#000",
      maxWidth = Infinity,
      baseline = "alphabetic",
      opacity = 1
    } = options;
    const content = String(value ?? "");
    if (Number.isFinite(maxWidth)) {
      fitSize(ctx, content, maxWidth, size, family, weight, Math.max(6, Math.min(size, 8)));
    } else {
      setFont(ctx, size, family, weight);
    }
    ctx.save();
    ctx.textAlign = align;
    ctx.textBaseline = baseline;
    ctx.fillStyle = colour;
    ctx.globalAlpha = opacity;
    if (Number.isFinite(maxWidth)) ctx.fillText(content, x, y, maxWidth);
    else ctx.fillText(content, x, y);
    ctx.restore();
  }

  function line(ctx, x1, y1, x2, y2, colour, width = 1, dash = []) {
    ctx.save();
    ctx.strokeStyle = colour;
    ctx.lineWidth = width;
    ctx.setLineDash(dash);
    ctx.beginPath();
    ctx.moveTo(x1, y1);
    ctx.lineTo(x2, y2);
    ctx.stroke();
    ctx.restore();
  }

  function roundedRect(ctx, x, y, width, height, radius, fill, stroke, lineWidth = 1) {
    ctx.save();
    ctx.beginPath();
    if (ctx.roundRect) {
      ctx.roundRect(x, y, width, height, radius);
    } else {
      ctx.moveTo(x + radius, y);
      ctx.arcTo(x + width, y, x + width, y + height, radius);
      ctx.arcTo(x + width, y + height, x, y + height, radius);
      ctx.arcTo(x, y + height, x, y, radius);
      ctx.arcTo(x, y, x + width, y, radius);
      ctx.closePath();
    }
    if (fill) {
      ctx.fillStyle = fill;
      ctx.fill();
    }
    if (stroke) {
      ctx.strokeStyle = stroke;
      ctx.lineWidth = lineWidth;
      ctx.stroke();
    }
    ctx.restore();
  }

  function paperTexture(ctx, palette, mode = "fine") {
    ctx.save();
    ctx.globalAlpha = mode === "dark" ? 0.12 : 0.16;
    ctx.strokeStyle = palette.accent;
    ctx.lineWidth = 0.45;
    for (let row = -1; row < 30; row += 1) {
      ctx.beginPath();
      for (let x = 0; x <= WIDTH; x += 5) {
        const y = row * 13 + 2 * Math.sin(x * 0.08 + row * 0.7) + 0.7 * Math.cos(x * 0.19 - row);
        if (x) ctx.lineTo(x, y);
        else ctx.moveTo(x, y);
      }
      ctx.stroke();
    }
    if (mode !== "dark") {
      ctx.globalAlpha = 0.14;
      ctx.fillStyle = palette.accent;
      for (let y = 7; y < HEIGHT; y += 11) {
        for (let x = 7; x < WIDTH; x += 11) ctx.fillRect(x, y, 0.7, 0.7);
      }
    }
    ctx.restore();
  }

  function perforations(ctx, x, y, width, height, colour) {
    ctx.save();
    ctx.fillStyle = colour;
    for (let cursor = y + 6; cursor < y + height - 4; cursor += 8) {
      ctx.beginPath();
      ctx.arc(x, cursor, 1.15, 0, Math.PI * 2);
      ctx.fill();
      ctx.beginPath();
      ctx.arc(x + width, cursor, 1.15, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.restore();
  }

  function watermark(ctx, data, palette, angle = -0.12) {
    if (!data.watermark) return;
    ctx.save();
    ctx.translate(WIDTH / 2, HEIGHT / 2 + 18);
    ctx.rotate(angle);
    setFont(ctx, 28, SANS, 800);
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillStyle = palette.accent;
    ctx.globalAlpha = 0.16;
    ctx.fillText(data.watermark, 0, 0);
    ctx.restore();
  }

  function cardMapApi() {
    if (global.CardMap?.draw) return global.CardMap;
    try {
      if (typeof CardMap !== "undefined" && CardMap?.draw) return CardMap;
    } catch {
      // The map script may not have been evaluated yet.
    }
    return null;
  }

  function routeMap(ctx, route, rect, palette, options = {}) {
    const map = cardMapApi();
    if (route && map?.draw) {
      try {
        const labels = map.draw(
          ctx,
          route,
          rect,
          palette.accent,
          palette.paper,
          options.weight || 2.2,
          {
            showTrainContext: document.getElementById("cardTrainContext")?.checked ?? true,
            showProvince: !["simple","cities"].includes(inputValue(["cardMapPreset"])),
            showCountry: !["simple","cities"].includes(inputValue(["cardMapPreset"])),
            showCities: !["simple","boundaries"].includes(inputValue(["cardMapPreset"])),
            showStations: inputValue(["cardMapPreset"]) === "stations" || (inputValue(["cardMapPreset"], "standard") === "standard" && Boolean(options.showStations)),
            fitPadding: options.fitPadding ?? 0.16,
            cityLimit: options.cityLimit ?? 8,
            cityRank: options.cityRank ?? 5
          }
        );
        const validRoute = Array.isArray(route.legs) &&
          route.legs.length === (route.stops?.length || 0) - 1 &&
          route.geometryAvailable !== false &&
          !route.gaps?.length;
        if (validRoute || labels.length) return true;
      } catch {
        // Keep the ticket usable when an optional map overlay cannot draw.
      }
    }
    const [x, y, width, height] = rect;
    roundedRect(ctx, x, y, width, height, 4, palette.pale, `${palette.accent}80`, 0.7);
    text(ctx, "乘车区间待匹配", x + width / 2, y + height / 2, Math.min(15, height / 2.5), {
      family: SERIF,
      align: "center",
      baseline: "middle",
      colour: palette.accent
    });
    return false;
  }

  function stationHeader(ctx, data, palette, options = {}) {
    const top = options.top ?? 82;
    const left = options.left ?? 32;
    const right = options.right ?? WIDTH - 32;
    const stationSize = options.stationSize ?? 34;
    text(ctx, data.fromTicket, left, top, stationSize, {
      family: options.family || SANS,
      weight: 800,
      colour: palette.ink,
      maxWidth: (right - left) * 0.36
    });
    text(ctx, data.toTicket, right, top, stationSize, {
      family: options.family || SANS,
      weight: 800,
      align: "right",
      colour: palette.ink,
      maxWidth: (right - left) * 0.36
    });
    text(ctx, data.train || "车次", (left + right) / 2, top - 10, 25, {
      family: MONO,
      weight: 800,
      align: "center",
      colour: palette.ink,
      maxWidth: 120
    });
    line(ctx, (left + right) / 2 - 54, top + 11, (left + right) / 2 + 54, top + 11, palette.ink, 1.35);
    line(ctx, (left + right) / 2 + 54, top + 11, (left + right) / 2 + 45, top + 5, palette.ink, 1.35);
  }

  function footer(ctx, data, palette, options = {}) {
    const y = options.y ?? 347;
    const left = options.left ?? 28;
    const right = options.right ?? WIDTH - 28;
    text(ctx, data.bottomNo, left, y, options.size ?? 10, {
      family: MONO,
      colour: palette.ink,
      maxWidth: right - left - 170
    });
    text(ctx, options.credit || "RAILWAY ATLAS · COMMEMORATIVE SAMPLE", right, y, 9, {
      family: MONO,
      align: "right",
      colour: palette.ink,
      maxWidth: 250
    });
  }

  function drawRedTicket(ctx, data, palette, route) {
    ctx.fillStyle = palette.paper;
    ctx.fillRect(0, 0, WIDTH, HEIGHT);
    paperTexture(ctx, palette);
    roundedRect(ctx, 12, 12, 616, 336, 5, null, palette.accent, 1.1);
    perforations(ctx, 12, 12, 616, 336, `${palette.accent}60`);
    watermark(ctx, data, palette);

    text(ctx, data.ticketNo, 28, 39, 18, { family: MONO, weight: 700, colour: palette.accent, maxWidth: 142 });
    text(ctx, "铁路客票 · 纪念样张", WIDTH / 2, 38, 19, {
      family: SERIF, weight: 800, align: "center", colour: palette.accent, maxWidth: 250
    });
    text(ctx, "检票：SAMPLE", 612, 38, 13, { family: SANS, weight: 700, align: "right", colour: palette.ink });
    stationHeader(ctx, data, palette, { top: 103, stationSize: 36, family: SERIF });
    text(ctx, data.dateText, 30, 145, 19, { family: SERIF, weight: 700, colour: palette.ink, maxWidth: 185 });
    text(ctx, data.departure ? `${data.departure} 开` : "开车时间　—", 320, 145, 18, {
      family: SERIF, weight: 700, align: "center", colour: palette.ink, maxWidth: 145
    });
    text(ctx, data.arrival ? `${data.arrival} 到` : "到达时间　—", 610, 145, 15, {
      family: SERIF, weight: 700, align: "right", colour: palette.ink, maxWidth: 125
    });
    text(ctx, `¥ ${data.price}`, 31, 177, 22, { family: MONO, weight: 800, colour: palette.ink, maxWidth: 120 });
    text(ctx, data.seatClass, 319, 177, 19, {
      family: SERIF, weight: 700, align: "center", colour: palette.ink, maxWidth: 110
    });
    text(ctx, `${data.car}车 ${data.seat}号`, 610, 177, 18, {
      family: SERIF, weight: 700, align: "right", colour: palette.ink, maxWidth: 180
    });
    line(ctx, 28, 190, 612, 190, `${palette.accent}9c`, 0.8);
    routeMap(ctx, route, [30, 198, 320, 117], palette, { showStations: false, weight: 2.6 });
    text(ctx, "乘车径路", 365, 216, 13, { family: SERIF, weight: 700, colour: palette.accent });
    text(ctx, data.route, 365, 237, 15, { family: SERIF, weight: 600, colour: palette.ink, maxWidth: 235 });
    text(ctx, data.passenger, 365, 267, 18, { family: SANS, weight: 700, colour: palette.ink, maxWidth: 220 });
    text(ctx, data.idNoDisplay, 365, 288, 12, { family: MONO, colour: palette.ink, maxWidth: 235 });
    text(ctx, data.notice, 365, 313, 12, { family: SANS, weight: 700, colour: palette.accent, maxWidth: 235 });
    line(ctx, 28, 329, 612, 329, `${palette.accent}a0`, 0.75, [2, 2]);
    footer(ctx, data, palette, { y: 344, credit: "RAILWAY ATLAS · 纪念图" });
  }

  function drawBlueVoucher(ctx, data, palette, route) {
    ctx.fillStyle = palette.paper;
    ctx.fillRect(0, 0, WIDTH, HEIGHT);
    paperTexture(ctx, palette, "fine");
    roundedRect(ctx, 8, 8, 624, 344, 6, null, `${palette.accent}b0`, 1);
    watermark(ctx, data, palette, -0.08);

    text(ctx, data.ticketNo, 28, 40, 19, { family: MONO, weight: 700, colour: "#d74455", maxWidth: 150 });
    text(ctx, "电子客票报销凭证 · 纪念样张", 320, 39, 18, {
      family: SERIF, weight: 800, align: "center", colour: palette.ink, maxWidth: 330
    });
    text(ctx, "检票：SAMPLE", 612, 39, 13, { family: SANS, weight: 700, align: "right", colour: palette.ink });
    stationHeader(ctx, data, palette, { top: 102, stationSize: 36, family: SANS });
    text(ctx, data.dateText, 30, 145, 18, { family: SANS, weight: 700, colour: palette.ink, maxWidth: 190 });
    text(ctx, data.departure || "—", 320, 145, 20, {
      family: MONO, weight: 800, align: "center", colour: palette.ink, maxWidth: 90
    });
    text(ctx, `${data.car}车 ${data.seat}号`, 610, 145, 16, {
      family: SANS, weight: 700, align: "right", colour: palette.ink, maxWidth: 175
    });
    text(ctx, `¥ ${data.price}`, 30, 176, 21, { family: MONO, weight: 800, colour: palette.ink, maxWidth: 120 });
    text(ctx, data.seatClass, 320, 176, 18, {
      family: SANS, weight: 700, align: "center", colour: palette.ink, maxWidth: 110
    });
    text(ctx, "仅供收藏使用", 610, 176, 16, {
      family: SANS, weight: 800, align: "right", colour: "#c83237", maxWidth: 180
    });
    roundedRect(ctx, 26, 190, 588, 73, 2, `${palette.pale}aa`, `${palette.accent}90`, 0.7);
    text(ctx, "旅客姓名", 39, 214, 13, { family: SANS, colour: palette.accent });
    text(ctx, data.passenger, 111, 214, 16, { family: SANS, weight: 700, colour: palette.ink, maxWidth: 120 });
    text(ctx, "证件号", 245, 214, 13, { family: SANS, colour: palette.accent });
    text(ctx, data.idNoDisplay, 305, 214, 13, { family: MONO, colour: palette.ink, maxWidth: 285 });
    text(ctx, "说明", 39, 244, 13, { family: SANS, colour: palette.accent });
    text(ctx, data.notice, 83, 244, 13, { family: SANS, weight: 700, colour: palette.ink, maxWidth: 500 });
    routeMap(ctx, route, [28, 274, 350, 51], palette, { showStations: false, weight: 1.7, fitPadding: 0.18 });
    text(ctx, data.route, 393, 294, 12, { family: SERIF, colour: palette.ink, maxWidth: 205 });
    text(ctx, "无二维码 · 无验证码 · 不具乘车或报销效力", 393, 316, 10, {
      family: SANS, weight: 700, colour: palette.accent, maxWidth: 205
    });
    ctx.fillStyle = palette.strip;
    ctx.fillRect(8, 331, 624, 21);
    text(ctx, data.bottomNo, 30, 346, 10, { family: MONO, colour: "#173b43", maxWidth: 360 });
    text(ctx, "RAILWAY ATLAS · SAMPLE", 610, 346, 9, { family: MONO, align: "right", colour: "#173b43" });
  }

  function drawVoucher(ctx, data, palette, route) {
    ctx.fillStyle = palette.paper;
    ctx.fillRect(0, 0, WIDTH, HEIGHT);
    paperTexture(ctx, palette);
    roundedRect(ctx, 18, 14, 604, 332, 2, palette.pale, palette.accent, 0.9);
    watermark(ctx, data, palette, -0.1);

    text(ctx, "铁路旅程报销凭证 · 纪念样张", 320, 38, 22, {
      family: SERIF, weight: 800, align: "center", colour: palette.ink, maxWidth: 380
    });
    text(ctx, "SAMPLE", 44, 38, 11, { family: MONO, weight: 700, colour: palette.accent });
    text(ctx, data.ticketNo, 596, 38, 12, { family: MONO, align: "right", colour: palette.accent, maxWidth: 180 });
    line(ctx, 30, 51, 610, 51, palette.accent, 0.75);
    text(ctx, "旅客", 40, 76, 12, { family: SANS, colour: palette.accent });
    text(ctx, data.passenger, 80, 76, 16, { family: SANS, weight: 700, colour: palette.ink, maxWidth: 125 });
    text(ctx, "证件", 250, 76, 12, { family: SANS, colour: palette.accent });
    text(ctx, data.idNoDisplay, 289, 76, 12, { family: MONO, colour: palette.ink, maxWidth: 310 });
    stationHeader(ctx, data, palette, { top: 122, stationSize: 32, family: SANS });
    text(ctx, data.dateText, 33, 158, 16, { family: SANS, colour: palette.ink, maxWidth: 165 });
    text(ctx, data.departure || "—", 320, 158, 17, { family: MONO, align: "center", colour: palette.ink });
    text(ctx, data.seatClass, 606, 158, 15, { family: SANS, align: "right", colour: palette.ink });
    roundedRect(ctx, 32, 174, 576, 71, 1, null, `${palette.accent}a0`, 0.7);
    text(ctx, "票价", 47, 200, 12, { family: SANS, colour: palette.accent });
    text(ctx, `¥ ${data.price}`, 92, 200, 18, { family: MONO, weight: 700, colour: palette.ink });
    text(ctx, "席位", 203, 200, 12, { family: SANS, colour: palette.accent });
    text(ctx, `${data.car}车 ${data.seat}号`, 245, 200, 16, { family: SANS, weight: 700, colour: palette.ink });
    text(ctx, "径路", 404, 200, 12, { family: SANS, colour: palette.accent });
    text(ctx, data.route, 442, 200, 12, { family: SERIF, colour: palette.ink, maxWidth: 152 });
    text(ctx, data.notice, 47, 228, 12, { family: SANS, weight: 700, colour: palette.accent, maxWidth: 530 });
    routeMap(ctx, route, [32, 256, 576, 65], palette, { showStations: false, weight: 2 });
    footer(ctx, data, palette, { y: 339, credit: "纪念样张 · 不生成官方凭证信息" });
  }

  function replicaFrame(ctx, palette, title, options = {}) {
    ctx.fillStyle = palette.paper;
    ctx.fillRect(0, 0, WIDTH, HEIGHT);
    paperTexture(ctx, palette, options.texture || "fine");
    roundedRect(ctx, 8, 8, 624, 344, options.radius ?? 5, null, `${palette.accent}b8`, options.borderWidth ?? 1);
    text(ctx, title, WIDTH / 2, 31, options.titleSize ?? 18, {
      family: options.titleFamily || SERIF,
      weight: 800,
      align: "center",
      colour: palette.ink,
      maxWidth: 330
    });
  }

  function replicaTop(ctx, data, palette, options = {}) {
    text(ctx, data.ticketNo, 28, options.ticketY ?? 32, options.ticketSize ?? 17, {
      family: MONO,
      weight: 700,
      colour: options.ticketColour || palette.accent,
      maxWidth: 170
    });
    text(ctx, data.gate, WIDTH - 28, options.gateY ?? 32, options.gateSize ?? 13, {
      family: SANS,
      weight: 700,
      align: "right",
      colour: palette.ink,
      maxWidth: 175
    });
  }

  function replicaStations(ctx, data, palette, options = {}) {
    const left = options.left ?? 30;
    const right = options.right ?? WIDTH - 30;
    const top = options.top ?? 91;
    const stationSize = options.stationSize ?? 31;
    const latinSize = options.latinSize ?? 13;
    const centre = (left + right) / 2;
    text(ctx, data.fromTicket, left, top, stationSize, {
      family: options.stationFamily || SERIF,
      weight: 800,
      colour: palette.ink,
      maxWidth: 180
    });
    text(ctx, data.fromLatin, left + 2, top + 21, latinSize, {
      family: SANS,
      weight: 600,
      colour: palette.ink,
      maxWidth: 170
    });
    text(ctx, data.train || "车次", centre, top - 8, options.trainSize ?? 26, {
      family: MONO,
      weight: 800,
      align: "center",
      colour: palette.ink,
      maxWidth: 120
    });
    line(ctx, centre - 49, top + 12, centre + 49, top + 12, palette.ink, 1.3);
    line(ctx, centre + 49, top + 12, centre + 40, top + 6, palette.ink, 1.3);
    text(ctx, data.toTicket, right, top, stationSize, {
      family: options.stationFamily || SERIF,
      weight: 800,
      align: "right",
      colour: palette.ink,
      maxWidth: 180
    });
    text(ctx, data.toLatin, right - 2, top + 21, latinSize, {
      family: SANS,
      weight: 600,
      align: "right",
      colour: palette.ink,
      maxWidth: 170
    });
  }

  function replicaFooter(ctx, data, palette, options = {}) {
    const y = options.y ?? 347;
    line(ctx, 24, y - 16, WIDTH - 24, y - 16, `${palette.accent}a0`, 0.75, [2, 2]);
    text(ctx, data.bottomNo, 28, y, options.numberSize ?? 10, {
      family: MONO,
      colour: palette.ink,
      maxWidth: 245
    });
  }

  function drawRedReplica(ctx, data, palette, route) {
    replicaFrame(ctx, palette, "铁路客票 · 纪念样张", {
      titleFamily: SERIF,
      titleSize: 19,
      radius: 4,
      borderWidth: 1.1
    });
    perforations(ctx, 8, 8, 624, 344, `${palette.accent}55`);
    watermark(ctx, data, palette, -0.08);
    replicaTop(ctx, data, palette, { ticketColour: palette.accent, gateSize: 13 });
    replicaStations(ctx, data, palette, { top: 91, stationSize: 33, stationFamily: SERIF });
    text(ctx, data.dateText, 30, 145, 17, {
      family: SERIF,
      weight: 700,
      colour: palette.ink,
      maxWidth: 190
    });
    text(ctx, data.departure ? `${data.departure} 开` : "开车时间　—", WIDTH / 2, 145, 16, {
      family: SERIF,
      weight: 700,
      align: "center",
      colour: palette.ink,
      maxWidth: 140
    });
    text(ctx, data.arrival ? `${data.arrival} 到` : "到达时间　—", WIDTH - 30, 145, 15, {
      family: SERIF,
      weight: 700,
      align: "right",
      colour: palette.ink,
      maxWidth: 130
    });
    text(ctx, `¥ ${data.price}`, 30, 174, 21, {
      family: MONO,
      weight: 800,
      colour: palette.ink,
      maxWidth: 120
    });
    text(ctx, data.mark, WIDTH / 2, 174, 17, {
      family: SERIF,
      weight: 800,
      align: "center",
      colour: palette.accent,
      maxWidth: 120
    });
    text(ctx, `${data.car}车 ${data.seat}号 · ${data.seatClass}`, WIDTH - 30, 174, 15, {
      family: SERIF,
      weight: 700,
      align: "right",
      colour: palette.ink,
      maxWidth: 205
    });
    line(ctx, 26, 187, WIDTH - 26, 187, `${palette.accent}9c`, 0.8);
    routeMap(ctx, route, [28, 196, 302, 105], palette, {
      showStations: false,
      weight: 2.55,
      fitPadding: 0.16,
      cityLimit: 6
    });
    text(ctx, "乘车径路", 350, 210, 12, {
      family: SERIF,
      weight: 800,
      colour: palette.accent
    });
    text(ctx, data.route, 350, 230, 14, {
      family: SERIF,
      weight: 600,
      colour: palette.ink,
      maxWidth: 255
    });
    text(ctx, data.passenger, 350, 254, 17, {
      family: SANS,
      weight: 700,
      colour: palette.ink,
      maxWidth: 255
    });
    text(ctx, data.idNoDisplay, 350, 273, 11, {
      family: MONO,
      colour: palette.ink,
      maxWidth: 255
    });
    text(ctx, data.issuer, 350, 291, 11, {
      family: SANS,
      colour: palette.ink,
      maxWidth: 255
    });
    text(ctx, data.notice, 350, 309, 11, {
      family: SANS,
      weight: 700,
      colour: palette.accent,
      maxWidth: 255
    });
    text(ctx, data.notice2, 350, 326, 10, {
      family: SANS,
      colour: palette.ink,
      maxWidth: 255
    });
    replicaFooter(ctx, data, palette, { y: 347, noticeSize: 10 });
  }

  function drawBlueReplica(ctx, data, palette, route) {
    replicaFrame(ctx, palette, "电子客票 · 纪念样张", {
      titleFamily: SANS,
      titleSize: 18,
      radius: 5,
      borderWidth: 1
    });
    watermark(ctx, data, palette, -0.09);
    replicaTop(ctx, data, palette, {
      ticketColour: "#c53c51",
      ticketSize: 18,
      gateSize: 13
    });
    replicaStations(ctx, data, palette, {
      top: 91,
      stationSize: 33,
      stationFamily: SANS,
      latinSize: 13
    });
    text(ctx, data.dateText, 30, 145, 17, {
      family: SANS,
      weight: 700,
      colour: palette.ink,
      maxWidth: 190
    });
    text(ctx, data.departure || "—", WIDTH / 2, 145, 19, {
      family: MONO,
      weight: 800,
      align: "center",
      colour: palette.ink,
      maxWidth: 86
    });
    text(ctx, data.arrival ? `${data.arrival} 到` : "—", WIDTH - 30, 145, 15, {
      family: SANS,
      weight: 700,
      align: "right",
      colour: palette.ink,
      maxWidth: 128
    });
    text(ctx, `¥ ${data.price}`, 30, 174, 21, {
      family: MONO,
      weight: 800,
      colour: palette.ink,
      maxWidth: 120
    });
    text(ctx, data.mark, WIDTH / 2, 174, 17, {
      family: SANS,
      weight: 800,
      align: "center",
      colour: palette.accent,
      maxWidth: 135
    });
    text(ctx, `${data.car}车 ${data.seat}号`, WIDTH - 30, 166, 15, {
      family: SANS,
      weight: 700,
      align: "right",
      colour: palette.ink,
      maxWidth: 175
    });
    text(ctx, data.seatClass, WIDTH - 30, 184, 14, {
      family: SANS,
      weight: 700,
      align: "right",
      colour: palette.ink,
      maxWidth: 175
    });
    roundedRect(ctx, 25, 193, 590, 126, 2, `${palette.pale}b5`, `${palette.accent}88`, 0.7);
    routeMap(ctx, route, [33, 201, 308, 106], palette, {
      showStations: false,
      weight: 2.2,
      fitPadding: 0.16,
      cityLimit: 6
    });
    text(ctx, "旅客姓名", 360, 214, 11, { family: SANS, colour: palette.accent });
    text(ctx, data.passenger, 424, 214, 14, {
      family: SANS,
      weight: 700,
      colour: palette.ink,
      maxWidth: 185
    });
    text(ctx, "证件号", 360, 236, 11, { family: SANS, colour: palette.accent });
    text(ctx, data.idNoDisplay, 424, 236, 11, {
      family: MONO,
      colour: palette.ink,
      maxWidth: 185
    });
    text(ctx, "售票处", 360, 258, 11, { family: SANS, colour: palette.accent });
    text(ctx, data.issuer, 424, 258, 11, {
      family: SANS,
      colour: palette.ink,
      maxWidth: 185
    });
    text(ctx, data.notice, 360, 280, 11, {
      family: SANS,
      weight: 800,
      colour: palette.accent,
      maxWidth: 240
    });
    text(ctx, data.notice2, 360, 299, 10, {
      family: SANS,
      colour: palette.ink,
      maxWidth: 240
    });
    text(ctx, data.route, 360, 316, 10, {
      family: SERIF,
      colour: palette.ink,
      maxWidth: 240
    });
    ctx.fillStyle = palette.strip;
    ctx.fillRect(8, 329, 624, 23);
    text(ctx, data.bottomNo, 28, 345, 10, {
      family: MONO,
      colour: palette.ink,
      maxWidth: 270
    });
  }

  function dashedBox(ctx, x, y, width, height, colour, radius = 2, dash = [5, 3], lineWidth = 1) {
    ctx.save();
    ctx.strokeStyle = colour;
    ctx.lineWidth = lineWidth;
    ctx.setLineDash(dash);
    ctx.beginPath();
    if (ctx.roundRect) ctx.roundRect(x, y, width, height, radius);
    else ctx.rect(x, y, width, height);
    ctx.stroke();
    ctx.restore();
  }
  // 2024 年全面数字化电子发票（铁路电子客票）的复刻样张。
  // 版式按国家税务总局公告 2024 年第 8 号附件 1 的区域顺序排：
  // 发票号码／开票日期、车次发到站、日期席位、票价、旅客、原票、二维码、
  // 电子客票号／标识信息／原发票号码、购买方、提示信息。
  function drawVoucherReplica(ctx, data, palette, route) {
    const ink = "#182325", teal = "#2f6f75";
    const paper = ctx.createLinearGradient(0, 0, 0, HEIGHT);
    paper.addColorStop(0, "#e3f4f6");
    paper.addColorStop(.55, "#d6eaec");
    paper.addColorStop(1, "#c7e1e4");
    ctx.fillStyle = paper;
    ctx.fillRect(0, 0, WIDTH, HEIGHT);
    paperTexture(ctx, { accent: teal }, "fine");
    ctx.save();
    ctx.strokeStyle = "rgba(47,111,117,.62)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    if (ctx.roundRect) ctx.roundRect(8, 8, 624, 344, 3);
    else ctx.rect(8, 8, 624, 344);
    ctx.stroke();
    ctx.restore();

    text(ctx, "电子发票（铁路电子客票）", WIDTH / 2, 31, 20, {
      family: SERIF, weight: 800, align: "center", colour: ink, maxWidth: 520
    });
    // 不复制真实发票监制章，只保留红色椭圆形样张印记。
    ctx.save();
    ctx.strokeStyle = "rgba(190,28,34,.66)";
    ctx.lineWidth = 1.1;
    ctx.beginPath();
    ctx.ellipse(WIDTH / 2, 45, 45, 18, 0, 0, Math.PI * 2);
    ctx.stroke();
    ctx.restore();
    text(ctx, "纪念样张", WIDTH / 2, 43, 6.5, { family: SANS, weight: 800, align: "center", colour: "rgba(190,28,34,.8)" });
    text(ctx, "不具报销效力", WIDTH / 2, 51, 4.5, { family: SANS, align: "center", colour: "rgba(190,28,34,.8)" });

    text(ctx, "发票号码：" + data.invoiceNo, 32, 65, 9.5, {
      family: MONO, colour: ink, maxWidth: 330
    });
    text(ctx, "开票日期：" + data.invoiceDateText, 608, 65, 9.5, {
      family: SANS, align: "right", colour: ink, maxWidth: 240
    });

    dashedBox(ctx, 34, 78, 468, 190, "rgba(47,111,117,.55)");
    ctx.save();
    ctx.fillStyle = "rgba(255,255,255,.18)";
    ctx.fillRect(34, 78, 468, 190);
    ctx.restore();

    text(ctx, data.train || "车次", 44, 100, 18, { family: MONO, weight: 800, colour: ink, maxWidth: 62 });
    text(ctx, "次", 98, 100, 8.5, { family: SANS, colour: ink });
    text(ctx, `${data.fromTicket}站`, 118, 100, 16, { family: SERIF, weight: 800, colour: ink, maxWidth: 128 });
    text(ctx, "→", 258, 99, 11, { family: SANS, colour: ink });
    text(ctx, `${data.toTicket}站`, 278, 100, 16, { family: SERIF, weight: 800, colour: ink, maxWidth: 128 });

    const dateLine = `${data.dateText}　${data.departure ? data.departure + " 开" : "时间未填"}　${data.seatClass || "席别"}　${data.car || "01"}车 ${data.seat || "01A"}号`;
    text(ctx, dateLine, 44, 128, 10.5, { family: SANS, weight: 700, colour: ink, maxWidth: 440 });

    const fareLine = `票价 ¥${data.price || "0.00"}` + (data.invoiceNet ? `　金额 ¥${data.invoiceNet}　税率 9%　税额 ¥${data.invoiceTax}` : "") + `　价税合计 ¥${data.price || "0.00"}`;
    text(ctx, fareLine, 44, 152, 9.5, { family: MONO, weight: 700, colour: ink, maxWidth: 440 });

    text(ctx, `乘车人：${data.passenger || "样张旅客"}　身份证件号：${data.idNoDisplay || "不填则不印"}`, 44, 177, 9.5, {
      family: SANS, colour: ink, maxWidth: 440
    });

    const through = paperKind() === "通票";
    const original = data.originalInvoiceNo
      ? `原发票号码：${data.originalInvoiceNo}`
      : through && (data.via || data.finalStation)
        ? [data.acceleration, data.via ? `经由 ${data.via}` : "", data.finalStation ? `至 ${data.finalStation}站` : "", data.validity ? `${data.validity}日内到有效` : ""].filter(Boolean).join("　")
        : "原票信息：—";
    text(ctx, original, 44, 200, 8.5, { family: SANS, colour: ink, maxWidth: 440 });

    text(ctx, "电子客票号：" + data.electronicTicketNo, 40, 246, 7.2, { family: MONO, colour: ink, maxWidth: 210 });
    text(ctx, "标识信息区：铁路电子客票", 254, 246, 7.2, { family: SANS, colour: ink, maxWidth: 130 });
    text(ctx, "原发票号码：" + (data.originalInvoiceNo || "—"), 470, 246, 6.8, {
      family: SANS, align: "right", colour: ink, maxWidth: 118
    });

    const qr = ticketCode(invoiceText(data));
    if (qr) JourneyKeepsakes.printQR(ctx, qr, 510, 116, 96);
    else text(ctx, "文字过长", 554, 164, 7, { family: SANS, align: "center", colour: ink });

    ctx.save();
    ctx.fillStyle = "rgba(47,111,117,.16)";
    ctx.fillRect(34, 272, 572, 24);
    ctx.restore();
    text(ctx, `购买方名称：${data.buyer || "个人"}`, 40, 288, 9, { family: SANS, colour: ink, maxWidth: 300 });
    text(ctx, `统一社会信用代码：${data.buyerTaxId || "—"}`, 600, 288, 8.5, {
      family: SANS, align: "right", colour: ink, maxWidth: 260
    });

    dashedBox(ctx, 34, 302, 572, 38, "rgba(47,111,117,.55)");
    text(ctx, data.invoiceNote || "本样张仅作旅程收藏，不是铁路电子发票，不能用于报销。", 320, 324, 8.5, {
      family: SANS, align: "center", colour: ink, maxWidth: 540
    });
  }

  function drawPaperTicket(ctx, data, palette, route, stub = false) {
    ctx.fillStyle = palette.paper;
    ctx.fillRect(0, 0, WIDTH, HEIGHT);
    paperTexture(ctx, palette, "fine");
    roundedRect(ctx, 14, 14, 612, 332, 3, null, palette.accent, 1);
    perforations(ctx, 14, 14, 612, 332, `${palette.accent}80`);
    ctx.save();
    ctx.translate(42, 245);
    ctx.rotate(-Math.PI / 2);
    text(ctx, "铁路客票 · 早期纸质车票样张", 0, 0, 14, { family: SERIF, weight: 700, colour: palette.accent });
    ctx.restore();
    text(ctx, data.ticketNo, 34, 43, 17, { family: MONO, weight: 700, colour: palette.accent, maxWidth: 160 });
    text(ctx, "旅程留念", 606, 43, 15, { family: SERIF, weight: 700, align: "right", colour: palette.accent });
    stationHeader(ctx, data, palette, { top: 104, stationSize: 35, family: SERIF });
    text(ctx, `${data.dateText}　${data.departure || "—"}`, 67, 145, 17, { family: SERIF, weight: 700, colour: palette.ink, maxWidth: 320 });
    text(ctx, data.seatClass, 606, 145, 17, { family: SERIF, weight: 700, align: "right", colour: palette.ink });
    text(ctx, `¥ ${data.price}`, 67, 177, 21, { family: MONO, weight: 800, colour: palette.ink });
    text(ctx, `${data.car}车 ${data.seat}号`, 606, 177, 17, { family: SERIF, weight: 700, align: "right", colour: palette.ink });
    routeMap(ctx, route, [67, 201, 500, 86], palette, { showStations: true, weight: 2.3, cityLimit: 6 });
    text(ctx, `${data.passenger} · ${data.idNoDisplay}`, 67, 309, 13, { family: SANS, colour: palette.ink, maxWidth: 500 });
    text(ctx, data.notice, 606, 309, 12, { family: SANS, weight: 700, align: "right", colour: palette.accent, maxWidth: 300 });
    if (stub) {
      ctx.save();
      ctx.strokeStyle = `${palette.accent}a0`;
      ctx.lineWidth = 0.7;
      ctx.setLineDash([3, 3]);
      ctx.beginPath();
      ctx.moveTo(548, 20);
      ctx.lineTo(548, 340);
      ctx.stroke();
      ctx.restore();
      text(ctx, "存根", 590, 82, 16, { family: SERIF, weight: 700, align: "center", colour: palette.accent });
      text(ctx, data.train, 590, 122, 17, { family: MONO, weight: 700, align: "center", colour: palette.ink, maxWidth: 66 });
      text(ctx, data.price, 590, 165, 16, { family: MONO, weight: 700, align: "center", colour: palette.ink, maxWidth: 66 });
      text(ctx, data.dateText, 590, 207, 10, { family: SANS, align: "center", colour: palette.ink, maxWidth: 82 });
      text(ctx, "SAMPLE", 590, 300, 10, { family: MONO, weight: 700, align: "center", colour: palette.accent, maxWidth: 72 });
    }
    footer(ctx, data, palette, { y: 338, credit: "纸票复刻风格 · 纪念图" });
  }

  function drawMagneticTicket(ctx, data, palette, route) {
    ctx.fillStyle = palette.paper;
    ctx.fillRect(0, 0, WIDTH, HEIGHT);
    paperTexture(ctx, palette);
    roundedRect(ctx, 10, 10, 620, 340, 5, null, palette.accent, 1);
    ctx.fillStyle = palette.strip;
    ctx.fillRect(10, 292, 620, 58);
    for (let x = 14; x < 626; x += 9) {
      ctx.fillStyle = `${palette.pale}55`;
      ctx.fillRect(x, 292, 3, 58);
    }
    watermark(ctx, data, palette, -0.1);
    text(ctx, "铁路磁介质客票 · 纪念样张", 30, 40, 19, { family: SANS, weight: 800, colour: palette.accent, maxWidth: 330 });
    text(ctx, data.ticketNo, 610, 40, 14, { family: MONO, align: "right", colour: palette.ink, maxWidth: 170 });
    stationHeader(ctx, data, palette, { top: 104, stationSize: 35, family: SANS });
    text(ctx, `${data.dateText}　${data.departure || "—"}`, 31, 146, 17, { family: SANS, weight: 700, colour: palette.ink, maxWidth: 285 });
    text(ctx, `${data.car}车 ${data.seat}号`, 610, 146, 17, { family: SANS, weight: 700, align: "right", colour: palette.ink, maxWidth: 180 });
    text(ctx, `¥ ${data.price}`, 31, 177, 21, { family: MONO, weight: 800, colour: palette.ink });
    text(ctx, data.seatClass, 610, 177, 17, { family: SANS, weight: 700, align: "right", colour: palette.ink });
    routeMap(ctx, route, [31, 195, 350, 79], palette, { showStations: false, weight: 2.1 });
    text(ctx, data.route, 401, 216, 14, { family: SERIF, colour: palette.ink, maxWidth: 195 });
    text(ctx, data.passenger, 401, 245, 16, { family: SANS, weight: 700, colour: palette.ink, maxWidth: 195 });
    text(ctx, data.notice, 401, 268, 11, { family: SANS, weight: 700, colour: palette.accent, maxWidth: 195 });
    text(ctx, data.bottomNo, 30, 327, 10, { family: MONO, colour: "#e7f4f6", maxWidth: 360 });
  }

  function drawRouteCard(ctx, data, palette, route, variant) {
    ctx.fillStyle = palette.paper;
    ctx.fillRect(0, 0, WIDTH, HEIGHT);
    paperTexture(ctx, palette, variant === "night" ? "dark" : "fine");
    if (variant === "night") {
      ctx.save();
      ctx.fillStyle = "#f6d58e";
      for (let index = 0; index < 36; index += 1) {
        const x = (index * 97) % WIDTH;
        const y = (index * 53) % 170;
        ctx.globalAlpha = 0.28 + (index % 4) * 0.08;
        ctx.fillRect(x, y, 1.2, 1.2);
      }
      ctx.restore();
    }
    roundedRect(ctx, 20, 16, 600, 322, 5, null, `${palette.accent}9c`, 0.8);
    text(ctx, variant === "night" ? "夜行铁路 · 路线明信片" : "铁路漫游 · 路线明信片", 31, 42, 18, {
      family: SERIF, weight: 800, colour: palette.accent, maxWidth: 280
    });
    text(ctx, data.train || "车次", 609, 41, 19, { family: MONO, weight: 800, align: "right", colour: palette.ink, maxWidth: 100 });
    text(ctx, `${data.from} → ${data.to}`, 31, 71, 25, {
      family: variant === "night" ? SANS : SERIF,
      weight: 800,
      colour: palette.ink,
      maxWidth: 565
    });
    routeMap(ctx, route, [31, 85, 578, 177], palette, {
      showStations: true,
      weight: variant === "night" ? 3.2 : 2.8,
      cityLimit: 12,
      fitPadding: 0.18
    });
    text(ctx, data.caption, 31, 292, 16, { family: SERIF, colour: palette.ink, maxWidth: 365 });
    text(ctx, data.dateText, 609, 292, 13, { family: MONO, align: "right", colour: palette.ink, maxWidth: 180 });
    line(ctx, 31, 311, 609, 311, `${palette.accent}90`, 0.8);
    text(ctx, `${data.route} · ${data.stops.length || "—"}站`, 31, 330, 11, { family: SANS, colour: palette.ink, maxWidth: 370 });
    if (data.watermark) text(ctx, data.watermark, 609, 330, 10, { family: SANS, weight: 700, align: "right", colour: palette.accent, maxWidth: 245 });
  }

  function drawInkCard(ctx, data, palette, route) {
    ctx.fillStyle = palette.paper;
    ctx.fillRect(0, 0, WIDTH, HEIGHT);
    ctx.save();
    ctx.globalAlpha = 0.12;
    for (let x = 0; x < WIDTH; x += 12) {
      line(ctx, x, 0, x + HEIGHT, HEIGHT, palette.ink, 0.35);
    }
    ctx.restore();
    roundedRect(ctx, 20, 16, 600, 322, 0, null, palette.ink, 1);
    text(ctx, "铁路路线图 · 黑白线稿样张", 31, 42, 18, { family: SERIF, weight: 800, colour: palette.ink, maxWidth: 310 });
    text(ctx, data.train || "车次", 609, 41, 18, { family: MONO, weight: 800, align: "right", colour: palette.ink });
    text(ctx, `${data.from} → ${data.to}`, 31, 72, 24, { family: SERIF, weight: 800, colour: palette.ink, maxWidth: 560 });
    routeMap(ctx, route, [31, 86, 578, 177], palette, {
      showStations: true,
      weight: 2,
      cityLimit: 12,
      fitPadding: 0.18
    });
    text(ctx, data.caption, 31, 294, 16, { family: SERIF, colour: palette.ink, maxWidth: 370 });
    text(ctx, [data.dateText, data.watermark].filter(Boolean).join(" · "), 609, 294, 11, { family: MONO, align: "right", colour: palette.ink, maxWidth: 240 });
    line(ctx, 31, 312, 609, 312, palette.ink, 0.7);
    text(ctx, data.bottomNo, 609, 330, 10, { family: MONO, align: "right", colour: palette.ink, maxWidth: 200 });
  }

  let cachedTicketText, cachedTicketQR;
  function ticketText(data, stock) {
    const fields = [
      ["车次",data.train],["出发站",data.from],["到达站",data.to],["乘车日期",data.date],["发车时间",data.departure],
      ["席别",data.seatClass],["车厢",data.car],["席位",stock.seat],["票价",data.price],["标记",data.mark],
      ["检票",data.gate],["组号",stock.group],["上票号",stock.top],["下票号",stock.bottom],["乘车人",data.passenger],["证件",data.idNoDisplay],
      ["证件类型",stock.document],["发售处",stock.issuer],["出发站拼音",data.fromLatin === "ORIGIN" ? "" : data.fromLatin],
      ["到达站拼音",data.toLatin === "DESTINATION" ? "" : data.toLatin],["票种",stock.kind],
      ["票面用语",stock.usage],["补充用语",stock.fifth && stock.sixth],["事由",data.purpose],["签证",data.visa],
      ["加快等级",data.acceleration],["经由",data.via],["终到站",data.finalStation],["有效期",data.validity],
      ["说明",stock.notice],["补充",stock.notice2]
    ];
    return ["铁路图鉴 · 收藏样张", ...fields.filter(([,v]) => v).map(([k,v]) => k+"："+v.replace(/[\r\n]+/g," ")),
      "https://wongary.github.io/railway-atlas"].join("\n");
  }
  function invoiceText(data) {
    return ["铁路图鉴 · 电子发票纪念样张",
      "发票号码："+data.invoiceNo,"开票日期："+data.invoiceDateText,
      "电子客票号："+data.electronicTicketNo,"购买方名称："+data.buyer,
      "车次："+data.train+" "+data.from+"→"+data.to,
      "乘车："+data.date+" "+data.departure+"开",
      "席别："+data.seatClass+" "+data.car+"车"+data.seat,
      "票价："+data.price,"乘车人："+data.passenger,
      "身份证件号："+data.idNoDisplay,
      "说明：纪念样张，不能用于报销",
      "https://wongary.github.io/railway-atlas"].filter(line=>line && !line.endsWith("：")).join("\n");
  }
  function stockFields(data, receipt) {
    const kind=paperKind(), doc=data.profileDocument ?? rawField("paperDocument");
    const usage=rawField("postcardUsage")==="blank" ? "" : inputValue(["postcardUsage"]);
    const fifth=kind==="退票费凭证" || (kind==="乘车票" && usage!=="仅供报销使用");
    const through=kind==="通票";
    return {
      top:rawField("postcardTicketNo",data.ticketNo),bottom:rawField("postcardBottomNo",data.bottomNo),
      group:rawField("postcardGroupNo"),
      seat: !data.seat || /号$|铺$|包厢$|^无座$|^不对号入座$/.test(data.seat) ? data.seat : data.seat+"号",
      issuer:printedOffice(),kind,usage,
      fifth:through ? [data.acceleration,data.via?`经由 ${data.via}`:"",data.finalStation?`至 ${data.finalStation}站`:""].filter(Boolean).join("　") : (fifth?usage:""),
      sixth:through ? (data.validity?`${data.validity}日内到有效`:"") : (fifth?(kind==="退票费凭证"?"仅供报销使用":""):usage),
      document: element("paperNamed")?.checked===false?"":(doc==="HZ"?"HZ"+rawField("paperRegion").toUpperCase().replace(/[^A-Z0-9]/g,"").slice(0,3):doc==="JM"?"JM":""),
      notice:rawField("postcardNotice",defaults()[0]),notice2:rawField("postcardNotice2",defaults()[1])
    };
  }
  function ticketCode(payload) {
    if (payload !== cachedTicketText) {
      cachedTicketText = payload;
      try { cachedTicketQR = JourneyKeepsakes.drawQR(payload); }
      catch { cachedTicketQR = null; }
    }
    return cachedTicketQR;
  }
  function stockTicket(ctx, data, blue, receipt = false) {
    const paper = ctx.createLinearGradient(0,0,0,404);
    paper.addColorStop(0, blue ? "#d3e9ec" : "#f4d7d0");
    paper.addColorStop(.6, blue ? "#e6f0ec" : "#f8e1d4");
    paper.addColorStop(1, blue ? "#bbdce0" : "#edc4bd");
    ctx.fillStyle=paper;ctx.fillRect(0,0,640,404);
    const ink="#212621", tint=blue?"#418995":"#a25857";
    const row=(v,x,y,size,width,align="left",colour=ink)=>
      PaperTicket.row(ctx,v,x,y,size,width,align,colour);
    // Ticket stock has a station suffix in a smaller face on the same baseline.
    function station(value, latin, x) {
      const name=value.replace(/站$/,""), chars=Array.from(name);
      const title=chars.length===2 ? chars.join("　") : name;
      row([{text:title,role:"station"},{text:"站",factor:.53,rise:.12,gap:.08}],x,95,38,198,"center");
      row([{text:latin,role:"times"}],x,121,25,188,"center");
    }
    paperTexture(ctx,{accent:tint});
    ctx.save();ctx.fillStyle=blue?"#f6f9f8":"#fff5ef";
    for(let i=9;i<(blue?404:640);i+=12) for(const side of [0,blue?640:404]){
      ctx.beginPath();ctx.arc(blue?side:i,blue?i:side,1.7,0,2*Math.PI);ctx.fill();
    }
    ctx.restore();
    if(rawField("paperSide")==="back"){
      const travel=PaperTicket.travelKind(paperKind());
      row(travel?"乘车须知":"报销凭证使用须知",320,72,31,580,"center");
      const copy=rawField("paperBackText") || (travel ?
        "请按票面记载的日期、车次和区间乘车。\n实名制车票请随身携带购票时使用的有效身份证件。" :
        "报销凭证请妥善保管，遗失不补。\n退票、改签时请按铁路规定办理。");
      const lines=Array.from(copy.split(/\r?\n/)).flatMap(l=>l.match(/.{1,33}/gu)||[""]);
      const step=Math.min(31,200/Math.max(1,lines.length));
      lines.forEach((l,i)=>row(l,45,112+i*step,Math.min(17,step*.86),550));
      if(!blue && element("paperStripe").checked){ctx.fillStyle="#493e39";ctx.fillRect(0,332,640,21);}
      row("铁路图鉴 · 旅程收藏",320,383,14,560,"center");return;
    }
    if (!blue) {
      ctx.save();
      ctx.strokeStyle = "rgba(162,88,87,.15)"; ctx.lineWidth = .5;
      ctx.beginPath();
      for (let x = -404; x <= 640; x += 3.5) {
        ctx.moveTo(x, 0); ctx.lineTo(x + 404, 404);
      }
      ctx.stroke();
      ctx.fillStyle = "rgba(162,88,87,.17)"; ctx.font = `500 12px ${SANS}`;
      ctx.textAlign = "center"; ctx.textBaseline = "middle";
      for (let r = 0; r < 7; r++) for (let c = 0; c < 6; c++)
        ctx.fillText("中国铁路 · 纪念", c * 130 + (r % 2) * 55, r * 65 + 14);
      ctx.restore();
    }
    if (receipt) {
      // An original train silhouette in the paper tint, behind the printed fields.
      ctx.save();
      ctx.fillStyle = "#a6ced2"; ctx.globalAlpha = .37;
      ctx.beginPath(); ctx.moveTo(166,235); ctx.quadraticCurveTo(197,202,266,201);
      ctx.lineTo(640,194); ctx.lineTo(640,225); ctx.lineTo(179,241);
      ctx.quadraticCurveTo(158,242,166,235); ctx.fill();
      ctx.fillStyle = "#78afb6";
      for (let x=276;x<640;x+=19) ctx.fillRect(x,205-(x-276)/65,12,6);
      ctx.beginPath();ctx.moveTo(192,223);ctx.quadraticCurveTo(211,207,253,205);
      ctx.lineTo(247,214);ctx.closePath();ctx.fill();ctx.restore();
    }
    const stock = stockFields(data, receipt);
    const topNumber = stock.group
      ? [{text:stock.group,factor:.78,gap:.18},{text:stock.top,role:"station"}]
      : [{text:stock.top,role:"station"}];
    row(topNumber,25,38,stock.group?24:27,stock.group?260:230,"left","#e00000");
    if(data.gate)row(/^检票/.test(data.gate)?data.gate:`检票：${data.gate}`,615,37,26,268,"right");
    station(data.fromTicket,data.fromLatin==="ORIGIN" ? "" : data.fromLatin,140);
    station(data.toTicket,data.toLatin==="DESTINATION" ? "" : data.toLatin,494);
    row([{text:data.train,role:"train",field:"trainCode"}],320,90,36,136,"center");
    line(ctx,261,98,379,98,ink,1.6);line(ctx,372,93,379,98,ink,1.6);
    const unit = (text,gap=.07) => ({text,factor:.59,rise:.16,gap});
    const date = /^(\d{4})-(\d{2})-(\d{2})$/.exec(data.date);
    const calendar = date ? [{text:date[1],field:"year"},unit("年"),{text:date[2],field:"month",gap:.12},
      unit("月"),{text:date[3],field:"day",gap:.12},unit("日")] : [{text:data.dateText}];
    row(data.departure?[...calendar,{text:data.departure,field:"time",gap:.35},unit("开")]:calendar,26,156,31,350);
    const seat = /^([0-9A-Za-z]+)(.*)$/u.exec(stock.seat);
    row([...(data.car?[{text:data.car,field:"coach"},unit("车")]:[]), ...(seat ?
      [{text:seat[1],field:"seat",gap:.31},unit(seat[2])] : [{text:stock.seat,gap:.31}])],482.5,156,31,209,"center");
    if(data.price) {
      const parts=data.price.split(".");
      row([{text:"¥",factor:.83,rise:.065,field:"fareSign"},{text:parts[0],field:"fare",gap:.15},
        {text:parts.length>1 ? "."+parts.slice(1).join(".") : "",field:"fraction"},unit("元")],26,192,32,190);
    }
    {
      const marks = data.marks, size = Math.min(24, Math.floor((145-(data.customMark?40:0))/Math.max(1,marks.length))-2);
      const extra = data.customMark ? Math.min(60,Math.max(22,158-marks.length*(size+2))) : 0;
      const left = 310 - (marks.length*(size+2)+extra)/2;
      marks.forEach((mark, index) => {
        const x = left + (index + .5)*(size+2);
        ctx.save(); ctx.strokeStyle = ink; ctx.lineWidth = 1;
        ctx.beginPath(); ctx.arc(x,184,size/2,0,Math.PI*2); ctx.stroke(); ctx.restore();
        row(mark,x,184+size*.28,size-5,size-2,"center");
      });
      if (extra) row(data.customMark,left+marks.length*(size+2)+extra/2,191,16,extra,"center");
    }
    row(data.seatClass,480,192,23,190,"center");
    row(stock.fifth,27,230,25,435);row(stock.sixth,27,259,25,435);
    if(data.purpose) row("事由："+data.purpose,27,278,13,230);
    if(data.visa) row("签证："+data.visa,266,278,13,203);
    row([{text:data.idNoDisplay,field:"identity"},{text:data.passenger,factor:25/31,gap:data.idNoDisplay ? 15/31 : 0}],27,301,31,442);
    if(element("paperFrame")?.checked){ctx.save();ctx.strokeStyle=tint;ctx.setLineDash([4,3]);ctx.strokeRect(32,307,420,53);ctx.restore();}
    row(stock.notice,242,328,21,401,"center");row(stock.notice2,242,351,21,400,"center");
    const useRide = element("printRideQR")?.checked && !element("rideShareResult")?.hidden;
    const compact = !useRide && !element("fullTicketQR")?.checked;
    const compactText = ["铁路纪念票", `${data.date} ${data.train}`, `${data.from} → ${data.to}`,
      stock.top, "https://wongary.github.io/railway-atlas"].filter(Boolean).join("\n");
    const qr = useRide ? element("rideShareQR") : ticketCode(compact ? compactText : ticketText(data,stock));
    if (qr) {
      const size = compact ? 80 : 134;
      JourneyKeepsakes.printQR(ctx,qr,547-size/2,295-size/2,size);
    } else {
      row("文字过长，无法编码",547,302,13,134,"center");
    }
    if (blue) {
      ctx.save(); ctx.font=`5.5px ${SANS}`; ctx.textAlign="left"; ctx.textBaseline="middle"; ctx.fillStyle=tint;
      for (let x=0;x<640;x+=7.6) ctx.fillText("CR",x,366);
      ctx.fillStyle="#8ac5cb";ctx.fillRect(0,370,640,34);ctx.restore();
    }
    const printedDoc = blue && stock.document === "JM" && stock.issuer.endsWith("售") ? "" : stock.document;
    row([{text:stock.bottom,role:"serial",factor:PaperTicket.serialSize(),field:"serialNumber"},
      {text:printedDoc,role:"serial",factor:.90,gap:.90,field:"docSuffix"}],27,395,26,stock.issuer?320:576);
    row(stock.issuer,350,394,19,266);
  }

  function drawTicketFace(ctx, style, palette, journey) {
    const key = normalizeStyle(style);
    const variant = String(style || "");
    const colours = { ...PALETTES[key], ...(palette || {}) };
    const data = resolveData(journey,{usePassenger:variant==="stock-receipt"});
    ctx.save();
    ctx.clearRect(0, 0, WIDTH, HEIGHT);
    if (variant === "stock-receipt" || variant === "stock-red" || variant === "stock-blue") stockTicket(ctx,data,variant !== "stock-red",variant === "stock-receipt");
    else if (key === "red-replica") drawRedReplica(ctx, data, colours, journey);
    else if (key === "blue-replica") drawBlueReplica(ctx, data, colours, journey);
    else if (key === "voucher-replica") drawVoucherReplica(ctx, data, colours, journey);
    else if (key === "red") drawRedTicket(ctx, data, colours, journey);
    else if (key === "blue") drawBlueVoucher(ctx, data, colours, journey);
    else if (key === "voucher") drawVoucher(ctx, data, colours, journey);
    else if (key === "paper") drawPaperTicket(ctx, data, colours, journey, variant === "paper-stub");
    else if (key === "magnetic") drawMagneticTicket(ctx, data, colours, journey);
    else if (key === "night") drawRouteCard(ctx, data, colours, journey, "night");
    else if (key === "ink") drawInkCard(ctx, data, colours, journey);
    else drawRouteCard(ctx, data, colours, journey, variant === "map-stops" ? "map-stops" : "map");
    ctx.restore();
    return data;
  }

  global.drawTicketFace = drawTicketFace;
  global.RailwayTicketFace = {
    draw: drawTicketFace,
    setupEditor,
    syncNumbers,
    ticketText(journey, receipt = true) {
      const data = resolveData(journey,{usePassenger:receipt});
      return ticketText(data,stockFields(data,receipt));
    },
    invoiceText(journey) {
      return invoiceText(resolveData(journey,{usePassenger:true}));
    },
    styles: Object.keys(STYLE_ALIASES),
    palettes: PALETTES,
    readData: resolveData,
    applyPrinted(number, serial) { return applyPrintedImpl(number, serial); },
    randomizeFields({ onlyEmpty = true, group = "all" } = {}) {
      const from = inputValue(["postcardFrom"], "出发");
      const to = inputValue(["postcardTo"], "到达");
      const seed = `${Date.now()}-${++randomizationSerial}-${from}-${to}`;
      const next = random(seed);
      const top = "R" + randomDigits(next,6);
      const fields = {
        postcardTicketNo: top,
        postcardPassenger: `旅客${String(Math.floor(next() * 90) + 10)}`,
        postcardIdNo: `RA${randomDigits(next, 2)}****${randomDigits(next, 4)}`,
        postcardPrice: String(Math.round(35 + next() * 665)),
        postcardCar: String(Math.floor(next() * 8) + 1).padStart(2, "0"),
        postcardSeat: `${String(Math.floor(next() * 16) + 1).padStart(2, "0")}${String.fromCharCode(65 + Math.floor(next() * 5))}`,
        postcardSeatClass: ["二等座", "一等座", "商务座", "硬卧", "软卧"][Math.floor(next() * 5)],
        postcardGate: "检票：样张",
        postcardFromLatin: latinStation(from) || "ORIGIN",
        postcardToLatin: latinStation(to) || "DESTINATION",
        postcardIssuer: "铁路图鉴 · 纪念样张",
        postcardNotice: defaults()[0],
        postcardNotice2: defaults()[1]
      };
      const applied = {};
      const groups = {numbers: ["postcardTicketNo"], identity: ["postcardPassenger","postcardIdNo"]};
      for (const [id, value] of Object.entries(fields)) {
        if (groups[group] && !groups[group].includes(id)) continue;
        const field = element(id);
        if (field && (!onlyEmpty || !String(field.value ?? field.textContent ?? "").trim())) {
          field.value = value;
        }
        applied[id] = field ? String(field.value ?? field.textContent ?? "").trim() : value;
      }
      if (group === "all" && element("postcardSeatClass")) {
        const available=seatsFor(inputValue(["postcardSeatClass"]));
        const seat=element("postcardSeat");
        const previous=seat.value;
        setOptions("postcardSeat",available);
        if (previous!=="__other" && !available.includes(previous)) seat.value=available[0];
        applied.postcardSeat=seat.value;
      }
      if (group !== "identity" && element("linkTicketNumbers")) {
        const link = element("linkTicketNumbers"), bottom = element("postcardBottomNo");
        const middle = element("paperMiddleCode");
        if (!onlyEmpty && middle && !middle.dataset.manual && globalThis.TicketSaleCode) {
          middle.value = TicketSaleCode.generate(seed, {agency: rawField("postcardIssuer").includes("代售")});
          updateSaleNote();
        }
        if (!link.checked && !onlyEmpty) {
          const previous = bottom.value;
          link.checked = true;
          syncNumbers();
          const generated = bottom.value;
          link.checked = false;
          bottom.value = generated || previous;
          bottom.dataset.manualValue = bottom.value;
        }
        syncNumbers();
      }
      return applied;
    }
  };
})(globalThis);
