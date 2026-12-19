/* Shared by the map workspace and the standalone ticket page. */
const $ = (id) => document.getElementById(id);
const escapeHTML = (value) => String(value ?? "").replace(/[&<>"']/g, character => ({
  "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
}[character]));
const todayLocal = () => {
  const date = new Date();
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
};

function readStored(key, fallback) {
  try {
    const value = JSON.parse(localStorage.getItem(key) || "null");
    return value == null ? fallback : value;
  } catch {
    return fallback;
  }
}

function writeStored(key, value) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
    return true;
  } catch {
    showToast("浏览器存储空间不足，未能保存这项内容。");
    return false;
  }
}

function showToast(message) {
  const toast = $("appToast");
  if (!toast) return;
  toast.textContent = message;
  toast.hidden = false;
  clearTimeout(state.toastTimer);
  state.toastTimer = setTimeout(() => { toast.hidden = true; }, 2800);
}

async function exportAndroidArchive(name, blob, bridge) {
  const id=crypto.randomUUID(), size=blob.size, chunkSize=192*1024;
  if (bridge.onmessage) throw Error("请先完成当前文件的保存。");
  let pending;
  bridge.onmessage = e => {
    const result=JSON.parse(e.data);
    if (result.id===id && pending) pending(result.error);
  };
  const send = (op, fields={}, timeout=30000) => new Promise((resolve,reject) => {
    const timer=setTimeout(()=>{pending=null; reject(Error("Android 文件保存超时。"));},timeout);
    pending=error=>{clearTimeout(timer);pending=null;error?reject(Error(error)):resolve();};
    bridge.postMessage(JSON.stringify({id,op,...fields}));
  });
  try {
    await send("begin",{name,size});
    for (let offset=0;offset<size;offset+=chunkSize) {
      const bytes=new Uint8Array(await blob.slice(offset,offset+chunkSize).arrayBuffer());
      let binary="";
      for (let at=0;at<bytes.length;at+=8192) binary+=String.fromCharCode(...bytes.subarray(at,at+8192));
      await send("part",{offset,data:btoa(binary)});
    }
    await send("finish",{},600000);
  } catch(e) {
    bridge.postMessage(JSON.stringify({id,op:"cancel"})); throw e;
  } finally { bridge.onmessage=null; }
}

function downloadFile(name, blob) {
  if (location.hostname==="appassets.androidplatform.net" && window.RailwayFileExport) {
    if (name.endsWith(".zip")) {
      if (!window.RailwayArchiveExport) return Promise.reject(Error("请更新 Android 版以导出 ZIP。"));
      return exportAndroidArchive(name,blob,window.RailwayArchiveExport);
    }
    const reader=new FileReader();reader.onload=()=>RailwayFileExport.postMessage(JSON.stringify({name,data:reader.result.split(",")[1]}));
    reader.readAsDataURL(blob);return;
  }
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

const postcardCollectionFields = [
  "postcardFrom", "postcardTo", "postcardTrain", "postcardDate", "postcardTicketNo",
  "postcardPassenger", "postcardIdNo", "postcardPrice", "postcardDeparture", "postcardArrival",
  "postcardCar", "postcardSeat", "postcardSeatClass", "postcardGate", "postcardMark",
  "postcardIssuer", "postcardFromLatin", "postcardToLatin", "postcardBottomNo", "postcardRoute",
  "postcardNotice", "postcardNotice2", "postcardWatermark", "postcardCaption", "postcardStyle",
  "postcardUsage", "postcardUsageOther", "paperBackText", "paperNamed", "paperKind", "paperSide",
  "postcardSeatOther","postcardSeatClassOther","postcardCarOther",
  "paperPrintStation","paperStationPrefix","paperMiddleCode","paperIssueDate","paperDateCode","paperSuffix","linkTicketNumbers",
  "paperDocument","paperRegion","paperStripe","paperFrame","fullTicketQR","postcardGroupNo","postcardPurpose",
  "postcardVisa","postcardAcceleration","postcardVia","postcardFinalStation","postcardValidity","paperNoticePreset",
  "postcardInvoiceNo","postcardInvoiceDate","postcardBuyer","postcardBuyerTaxId","postcardOriginalInvoiceNo","postcardInvoiceNote"
];

function postcardCollectionSnapshot() {
  const fields = Object.fromEntries(postcardCollectionFields.map(id => {
    const element = $(id);
    if (!element) return [id, ""];
    return [id, id === "postcardIdNo" ? PaperTicket.mask(element.value,"") : element.type === "checkbox" ? element.checked : element.value];
  }));
  fields.marks = [...$("postcardMarks").querySelectorAll("input:checked")].map(input => input.value);
  return fields;
}

function canOpenPostcard(item) {
  const style = item?.fields?.postcardStyle;
  return !style || Array.from($("postcardStyle").options).some(option => option.value === style);
}

function applyPostcardFields(item) {
  const fields = item?.fields || {};
  // The list of seats is rebuilt when the class changes. Rebuild before restoring the seat code.
  if (fields.postcardSeatClass != null) {
    $("postcardSeatClass").value = fields.postcardSeatClass;
    $("postcardSeatClassOther").value = fields.postcardSeatClassOther || "";
    $("postcardSeatClass").dispatchEvent(new Event("change"));
  }
  for (const id of postcardCollectionFields) {
    const element = $(id), value = item?.fields?.[id];
    if (!element || value == null) continue;
    if (element.type === "checkbox") element.checked = Boolean(value);
    else element.value = String(value);
  }
  for (const id of ["postcardSeatClass", "postcardCar", "postcardSeat"]) {
    $(id + "Other").hidden = $(id).value !== "__other";
  }
  for (const mark of $("postcardMarks").querySelectorAll("input")) {
    mark.checked = Array.isArray(fields.marks) && fields.marks.includes(mark.value);
  }
  if (item?.fields?.paperMiddleCode != null) {
    $("paperMiddleCode").dataset.manual = "1";
    $("paperMiddleCode").dataset.rideKey = ["postcardFrom","postcardTo","postcardDate","postcardTrain"].map(id => ($(id)?.value || "").trim()).join("|");
    if (item.fields.paperPrintStation != null) $("paperPrintStation").dataset.manual = "1";
    RailwayTicketFace.syncNumbers();
  }
  drawPostcard();
}

function applyPostcardCollection(item) {
  if (!canOpenPostcard(item)) return showToast("这张明信片带有路线图，请在铁道漫游主站打开。");
  applyPostcardFields(item);
  void refreshPostcard();
  showToast("已载入本机明信片。");
}

let postcardSelection = new Set();
function updatePostcardSelection() {
  const count = postcardSelection.size;
  if ($("postcardSelectionCount")) $("postcardSelectionCount").textContent = count ? `${count} 张` : "";
  if ($("zipPostcardCollection")) $("zipPostcardCollection").disabled = !count;
  if ($("removePostcards")) $("removePostcards").disabled = !count;
  const all = $("postcardSelectAll");
  if (all) {
    all.checked = state.postcards.length > 0 && count === state.postcards.length;
    all.indeterminate = count > 0 && count < state.postcards.length;
  }
}
function toggleAllPostcards() {
  const on = $("postcardSelectAll").checked;
  postcardSelection = new Set(on ? state.postcards.map((_, index) => index) : []);
  const target = $("postcardCollection");
  target?.querySelectorAll(".select-postcard").forEach(input => { input.checked = on; });
  updatePostcardSelection();
}
function removeSelectedPostcards() {
  const count = postcardSelection.size;
  if (!count) return;
  if (!globalThis.confirm(`删除所选 ${count} 张本机明信片？此操作不能撤销。`)) return;
  const next = state.postcards.filter((_, index) => !postcardSelection.has(index));
  if (!writeStored(STORAGE.postcards, next)) return showToast("本机存储写入失败，未删除。");
  state.postcards = next;
  postcardSelection.clear();
  renderPostcardCollection();
  showToast(`已删除 ${count} 张明信片。`);
}

function renderPostcardCollection() {
  const target = $("postcardCollection");
  if (!target) return;
  postcardSelection.clear();
  if ($("postcardCollectionCount")) $("postcardCollectionCount").textContent = state.postcards.length ? `${state.postcards.length} 张` : "";
  target.innerHTML = state.postcards.map((item, index) => `
    <article class="record-item postcard-saved">
      <label class="postcard-select"><input type="checkbox" class="select-postcard" data-index="${index}" aria-label="选择 ${escapeHTML(item.title || "未命名明信片")}"></label>
      <div class="record-main">
        <strong>${escapeHTML(item.title || "未命名明信片")}</strong>
        <span>${escapeHTML(item.fields?.postcardDate || "")} · ${escapeHTML(item.fields?.postcardTrain || "")} · ${escapeHTML(item.fields?.postcardFrom || "")} → ${escapeHTML(item.fields?.postcardTo || "")}</span>
      </div>
      <div class="record-actions">
        <button class="mini-button load-postcard" data-index="${index}">载入</button>
        <button class="icon-button small remove-postcard" data-index="${index}" title="删除本机明信片" aria-label="删除本机明信片">×</button>
      </div>
    </article>`).join("") || `<p class="panel-note">还没有保存的明信片。</p>`;
  target.querySelectorAll(".select-postcard").forEach(input => {
    input.onchange = () => {
      const index = Number(input.dataset.index);
      if (input.checked) postcardSelection.add(index); else postcardSelection.delete(index);
      updatePostcardSelection();
    };
  });
  target.querySelectorAll(".load-postcard").forEach(button => {
    button.onclick = () => applyPostcardCollection(state.postcards[Number(button.dataset.index)]);
  });
  target.querySelectorAll(".remove-postcard").forEach(button => {
    button.onclick = () => {
      const index = Number(button.dataset.index);
      const next = state.postcards.filter((_, i) => i !== index);
      if (!writeStored(STORAGE.postcards, next)) return;
      state.postcards = next;
      renderPostcardCollection();
      showToast("已删除 1 张明信片。");
    };
  });
  updatePostcardSelection();
}

const stationPinyinOrder = new Intl.Collator("zh-Hans-u-co-pinyin");
function postcardStationInitials(name) {
  let station = name.trim().replace(/(.)站$/u, "$1");
  const readings = {"重庆":"CQ","长春":"CC","长沙":"CS","长治":"CZ","厦门":"XM","六安":"LA"};
  const prefix = Object.keys(readings).find(place => station.startsWith(place));
  let initials = prefix ? readings[prefix] : "";
  if (prefix) station = station.slice(prefix.length);
  const words = station.normalize("NFD").replace(/\p{M}/gu,"").match(/\p{Script=Han}|[0-9]+|(?:(?!\p{Script=Han})\p{L})+/gu) || [];
  for (const word of words) {
    if (/^\p{Script=Han}$/u.test(word)) {
      // ICU's pinyin index places each boundary immediately before its initial group.
      initials += [..."ABCDEFGHJKLMNOPQRSTWXYZ"].reverse().find(letter =>
        stationPinyinOrder.compare("\uFDD0" + letter, word) <= 0) || word;
    } else initials += /^\d/.test(word) ? word : word[0].toUpperCase();
  }
  return initials.slice(0,32) || "NA";
}

function postcardFilename() {
  const value = id => $("postcard" + id).value;
  const style = value("Style").replace(/[^a-z0-9]/gi,"").toUpperCase() || "NA";
  const day = value("Date").replace(/\D/g,"").slice(0,8) || "NA";
  const train = (value("Train").toUpperCase().match(/[A-Z0-9]+/g) || []).join("_").slice(0,32) || "NA";
  return [style,day,train,postcardStationInitials(value("From")),postcardStationInitials(value("To"))].join("-");
}

function savePostcardCollection() {
  const fields = postcardCollectionSnapshot();
  const stem = postcardFilename();
  const titles = new Set(state.postcards.map(item => item.title));
  let title = stem;
  for (let copy = 2; titles.has(title); copy++) title = `${stem}-${copy}`;
  if (state.postcards.length>=500) return showToast("合集已满，请先导出备份再整理。");
  const next = [{id: crypto.randomUUID?.() || String(Date.now()), title, fields}, ...state.postcards];
  if (writeStored(STORAGE.postcards, next)) {
    state.postcards=next;
    renderPostcardCollection();
    showToast("已保存到本机明信片合集。");
    return true;
  }
}

function exportPostcardCollection() {
  downloadFile("railway-atlas-postcard-collection.json",
    new Blob([JSON.stringify({version: 1, items: state.postcards}, null, 2)], {type: "application/json"}));
}

const zipCrcTable = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let value = n;
    for (let k = 0; k < 8; k++) value = value & 1 ? 0xEDB88320 ^ (value >>> 1) : value >>> 1;
    table[n] = value >>> 0;
  }
  return table;
})();
function zipCrc32(bytes) {
  let crc = 0xFFFFFFFF;
  for (const byte of bytes) crc = zipCrcTable[(crc ^ byte) & 0xFF] ^ (crc >>> 8);
  return (crc ^ 0xFFFFFFFF) >>> 0;
}
// 不压缩的 ZIP（store），只依赖浏览器自带 API；中文名用 UTF-8 标志。
function zipArchive(files) {
  const encoder = new TextEncoder(), chunks = [], central = [];
  let offset = 0;
  const header = (size, fill) => { const view = new DataView(new ArrayBuffer(size)); fill(view); return new Uint8Array(view.buffer); };
  for (const file of files) {
    const name = encoder.encode(file.name), crc = zipCrc32(file.bytes), size = file.bytes.length;
    chunks.push(header(30, v => {
      v.setUint32(0, 0x04034b50, true); v.setUint16(4, 20, true); v.setUint16(6, 0x0800, true);
      v.setUint16(8, 0, true); v.setUint16(10, 0, true); v.setUint16(12, 0x21, true);
      v.setUint32(14, crc, true); v.setUint32(18, size, true); v.setUint32(22, size, true);
      v.setUint16(26, name.length, true); v.setUint16(28, 0, true);
    }), name, file.bytes);
    central.push(header(46, v => {
      v.setUint32(0, 0x02014b50, true); v.setUint16(4, 20, true); v.setUint16(6, 20, true);
      v.setUint16(8, 0x0800, true); v.setUint16(10, 0, true); v.setUint16(12, 0, true);
      v.setUint16(14, 0x21, true); v.setUint32(16, crc, true); v.setUint32(20, size, true);
      v.setUint32(24, size, true); v.setUint16(28, name.length, true); v.setUint16(30, 0, true);
      v.setUint16(32, 0, true); v.setUint16(34, 0, true); v.setUint16(36, 0, true);
      v.setUint32(38, 0, true); v.setUint32(42, offset, true);
    }), name);
    offset += 30 + name.length + size;
  }
  const centralSize = central.reduce((sum, part) => sum + part.length, 0);
  const end = header(22, v => {
    v.setUint32(0, 0x06054b50, true); v.setUint16(4, 0, true); v.setUint16(6, 0, true);
    v.setUint16(8, files.length, true); v.setUint16(10, files.length, true);
    v.setUint32(12, centralSize, true); v.setUint32(16, offset, true); v.setUint16(20, 0, true);
  });
  return new Blob([...chunks, ...central, end], {type: "application/zip"});
}
const canvasBytes = canvas => new Promise((resolve, reject) => canvas.toBlob(async blob => {
  if (blob) resolve(new Uint8Array(await blob.arrayBuffer()));
  else reject(Error("明信片图片生成失败。"));
}, "image/png"));
async function zipPostcardCollection() {
  const indexes = [...postcardSelection].sort((a, b) => a - b);
  if (!indexes.length) return;
  if (indexes.some(index => !canOpenPostcard(state.postcards[index]))) {
    return showToast("所选合集含路线图，请在主站打包，或只选择纸票。");
  }
  const button = $("zipPostcardCollection"), label = button.textContent, snapshot = postcardCollectionSnapshot(), files = [];
  snapshot.postcardIdNo = $("postcardIdNo").value; // In-memory restore only, never included in the archive.
  try {
    button.disabled = true;
    await globalThis.PaperTicket?.readyFonts?.();
    const used = new Set();
    for (let n = 0; n < indexes.length; n++) {
      button.textContent = `正在打包 ${n + 1}/${indexes.length}`;
      applyPostcardFields(state.postcards[indexes[n]]);
      await refreshPostcard();
      drawPostcard();
      const stem = postcardFilename().replace(/[\\/:*?"<>|\u0000-\u001f]/g, "_").slice(0, 80) || `明信片-${n + 1}`;
      let name = stem;
      for (let copy = 2; used.has(name); copy++) name = `${stem}-${copy}`;
      used.add(name);
      files.push({name: name + ".png", bytes: await canvasBytes($("postcardPreview"))});
    }
    await downloadFile(`铁路明信片-${files.length}张.zip`, zipArchive(files));
    showToast(`已打包 ${files.length} 张明信片。`);
  } catch (error) {
    showToast(error.message || "明信片打包失败。");
  } finally {
    applyPostcardFields({fields: snapshot});
    void refreshPostcard();
    button.textContent = label;
    updatePostcardSelection();
  }
}

async function importPostcardCollection(event) {
  const file = event.currentTarget.files?.[0];
  event.currentTarget.value = "";
  if (!file) return;
  try {
    const value = JSON.parse(await file.text());
    const items = Array.isArray(value) ? value : value.items;
    if (!Array.isArray(items) || items.length > 500) throw Error("明信片合集格式无效。");
    const valid = items.filter(item => item && item.fields && typeof item.fields === "object")
      .map(item => ({id: item.id || crypto.randomUUID?.() || String(Date.now()), title: String(item.title || "未命名明信片"), fields: item.fields}));
    for (const card of valid) card.fields.postcardIdNo=PaperTicket.mask(card.fields.postcardIdNo,"");
    const next = [...valid, ...state.postcards];
    if (next.length>500) throw Error("导入后将超过 500 张，原合集未改。");
    if (writeStored(STORAGE.postcards, next)) {
      state.postcards=next;
      renderPostcardCollection();
      showToast(`已读取 ${valid.length} 张本机明信片。`);
    }
  } catch (error) {
    showToast(error.message || "无法读取明信片合集。");
  }
}

// 折叠字段组的标题行显示当前值：不展开也能看到席位、票价、乘车人和票号。
function updatePostcardGroups(identity) {
  const value = id => ($(id)?.value || "").trim();
  const picked = id => $(id)?.value === "__other" ? value(id + "Other") : value(id);
  const set = (id, text) => { if ($(id)) $(id).textContent = text; };
  const seatClass = picked("postcardSeatClass");
  const seat = [seatClass, PaperTicket.paperPlace(picked("postcardCar"),picked("postcardSeat"),seatClass).line,
    value("postcardPrice") ? "¥" + value("postcardPrice").replace(/^¥\s*/, "") : ""].filter(Boolean);
  set("groupSeatValue", seat.join(" · "));
  set("groupPassengerValue", !$("paperNamed")?.checked ? "非实名" : value("postcardPassenger") || (identity?.state === "ready" ? identity.text : "本人信息"));
  set("groupNumberValue", [value("postcardTicketNo"), value("postcardBottomNo")].filter(Boolean).join(" · "));
  const usage = $("postcardUsage");
  const usageText = !$("postcardUsageFields") || $("postcardUsageFields").hidden ? "" :
    usage?.value === "__other" ? value("postcardUsageOther") : usage?.value === "blank" ? "" : usage?.value || "";
  set("groupTextValue", usageText || value("postcardNotice") || value("postcardCaption"));
  // 同名多码的出票站：在折叠区外标出，提醒核对
  const choices = $("paperStationChoice");
  const summary = document.querySelector(".serial-parts > summary");
  if (summary) {
    let flag = summary.querySelector(".serial-flag");
    if (!flag) { flag = document.createElement("span"); flag.className = "serial-flag"; summary.append(flag); }
    flag.textContent = choices && !choices.hidden && choices.options.length > 1 ? `站码 ${choices.options.length} 选 1` : "";
    const numbers = $("groupNumberValue");
    if (numbers && flag.textContent) numbers.textContent += " · 站码待核对";
  }
}
function drawPostcard() {
  const canvas = $("postcardPreview");
  if (!canvas) return;
  const style = $("postcardStyle").value;
  $("postcardUsageFields").hidden = $("paperFormatFields").hidden = !style.startsWith("stock-");
  $("paperHistory").hidden = !style.startsWith("stock-");
  $("invoiceFields").hidden = style !== "voucher-replica";
  $("paperThroughFields").hidden = $("paperKind").value !== "通票";
  $("postcardUsageCustomField").hidden = $("postcardUsage").value !== "__other";
  $("paperRegionField").hidden = !$("paperNamed").checked || $("paperDocument").value!=="HZ";
  $("postcardPassenger").disabled=$("postcardIdNo").disabled=$("paperDocument").disabled=!$("paperNamed").checked;
  const identity = globalThis.PaperVault?.summary?.();
  if (identity && $("paperIdentitySummary")) {
    $("paperIdentitySummary").textContent = identity.text;
    $("paperIdentityRow").dataset.state = identity.state;
    $("paperIdentityUnlock").hidden = identity.state !== "locked";
    $("paperIdentityManage").textContent = identity.state === "empty" ? "保存" : identity.state === "locked" ? "更换" : "管理";
  }
  updatePostcardGroups(identity);
  $("paperStripeField").hidden=style!=="stock-red" || $("paperSide").value!=="back";
  $("ticketQRNote").hidden = !style.startsWith("stock-") || $("paperSide").value==="back" || $("printRideQR")?.checked === true;
  $("downloadPostcard").disabled = !canExportPostcard();
  const routeNote = $("manualReceiptNote");
  if (routeNote) routeNote.hidden = Boolean(cardRoute?.geometryAvailable) || !canExportPostcard();
  const height = style.startsWith("stock-") ? 404 : 360;
  if (canvas.height !== height * 2) canvas.height = height * 2;
  const context = canvas.getContext("2d");
  if (!context) return;
  const width = 640;
  context.setTransform(1, 0, 0, 1, 0, 0);
  context.clearRect(0, 0, canvas.width, canvas.height);
  context.setTransform(canvas.width / width, 0, 0, canvas.height / height, 0, 0);
  if (globalThis.RailwayTicketFace?.draw) {
    globalThis.RailwayTicketFace.draw(context, style, undefined, cardRoute);
    if (cardRoute && ["map","night","ink"].includes(style) && globalThis.CardMap?.hasContours &&
        !["simple","cities"].includes($("cardMapPreset")?.value)) {
      context.save();
      context.font = "10px system-ui, sans-serif";
      context.textAlign = "center";
      context.fillStyle = style === "night" ? "#d1dcdd" : "#435b5b";
      context.fillText("边界改编自天地图 / 干旱区生态与资源科学数据中心 · CC BY 4.0 · 海岸线 Natural Earth", 320, 353, 580);
      context.restore();
    }
    return;
  }
  context.fillStyle = "#f3d6d0";
  context.fillRect(0, 0, width, height);
  context.fillStyle = "#a52d3b";
  context.font = '600 18px "Songti SC", serif';
  context.fillText("铁路漫游 · 纪念样张", 28, 38);
}
async function downloadPostcard() {
  if ($("postcardStyle").value.startsWith("stock-")) await PaperTicket.readyFonts();
  if (!canExportPostcard()) return;
  drawPostcard();
  const name = postcardFilename() + ".png";
  $("postcardPreview").toBlob(blob => {
    if (blob) downloadFile(name, blob);
    else showToast("明信片图片生成失败。");
  }, "image/png");
}

function setupPostcardEditor(openSettings = () => {}, onRouteInput = () => {}) {
  window.addEventListener("storage", event => {
    if (event.key !== STORAGE.postcards) return;
    state.postcards = readStored(STORAGE.postcards, []);
    renderPostcardCollection();
  });
  $("savePostcardCollection").addEventListener("click", savePostcardCollection);
  $("exportPostcardCollection").addEventListener("click", exportPostcardCollection);
  $("zipPostcardCollection").addEventListener("click", zipPostcardCollection);
  $("removePostcards").addEventListener("click", removeSelectedPostcards);
  $("postcardSelectAll").addEventListener("change", toggleAllPostcards);
  $("importPostcardCollection").addEventListener("change", importPostcardCollection);
  $("downloadPostcard").addEventListener("click", downloadPostcard);
  $("postcardDate").value=todayLocal();
  RailwayTicketFace.setupEditor(drawPostcard);
  $("paperIdentityUnlock").addEventListener("submit", async event => {
    event.preventDefault();
    const field = $("paperIdentityPass"), ok = await PaperVault.unlock(field.value);
    field.value = "";
    if (!ok) showToast("口令不符，未解锁。");
    drawPostcard();
  });
  $("paperIdentityManage").addEventListener("click", () => {
    openSettings();
    const section = $("paperVaultSection");
    section.open = true;
    section.scrollIntoView({block: "start", behavior: "smooth"});
    $("paperVaultPass").focus({preventScroll: true});
  });
  $("postcardRandomize").addEventListener("click", () => {
    globalThis.RailwayTicketFace?.randomizeFields?.({ onlyEmpty: true });
    drawPostcard();
  });
  for (const [button, group] of [["randomTicketNumbers", "numbers"], ["randomTicketIdentity", "identity"]]) {
    $(button).addEventListener("click", () => {
      RailwayTicketFace.randomizeFields({onlyEmpty: false, group});
      drawPostcard();
    });
  }
  ["postcardFrom", "postcardTo", "postcardTrain", "postcardDate"].forEach(id => {
    $(id).addEventListener("input", refreshPostcard);
    $(id).addEventListener("change", refreshPostcard);
  });
  for (const id of [
    "postcardTicketNo","postcardPassenger","postcardIdNo","postcardPrice",
    "postcardDeparture","postcardArrival","postcardCar","postcardSeat",
    "postcardSeatClass","postcardSeatClassOther","postcardSeatOther","postcardCarOther","postcardGate","postcardMark","postcardIssuer",
    "postcardFromLatin","postcardToLatin","postcardBottomNo","postcardNotice",
    "postcardNotice2","postcardWatermark","postcardCaption","postcardStyle","postcardUsage","postcardUsageOther"
  ]) {
    $(id).addEventListener("input", drawPostcard);
    $(id).addEventListener("change", drawPostcard);
  }
  for (const name of ["input", "change"]) $("postcardRoute").addEventListener(name, () => {
    onRouteInput();
    drawPostcard();
  });
}
