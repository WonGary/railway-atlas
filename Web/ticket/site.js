"use strict";
const STORAGE = {postcards: "railway-atlas-postcard-collection"};
const state = {postcards: readStored(STORAGE.postcards, [])};
const cardRoute = null;
let batchDefaults;

async function preparePassportCard(ride, style, sequence) {
  const ticket=ride.ticket || {};
  batchDefaults ??= postcardCollectionSnapshot();
  applyPostcardFields({fields:batchDefaults});
  $("postcardStyle").value=style;
  $("postcardStyle").dispatchEvent(new Event("change"));
  $("paperKind").value=style==="stock-receipt"?"报销凭证":"乘车票";
  $("paperKind").dispatchEvent(new Event("change"));
  for (const [name,value] of Object.entries({
    From:ride.from, To:ride.to, Train:ride.train, Date:ride.date, TicketNo:sequence, Departure:ride.departure,
    Arrival:ride.arrival, Gate:ride.gate, Price:ticket.fare, BottomNo:""
  })) $("postcard"+name).value=value ?? "";
  for (const [id,value] of [["postcardSeatClass",ticket.seatClass],["postcardCar",ticket.coach],["postcardSeat",ticket.seat]]) {
    const select=$(id), text=String(value ?? "");
    select.value=[...select.options].some(o=>o.value===text)?text:"__other";
    select.dispatchEvent(new Event("change"));
    $(id+"Other").value=text;
  }
  for (const mark of $("postcardMarks").querySelectorAll("input")) {
    mark.checked=!mark.disabled && (mark.value==="学" ? /学生|学票/.test(ticket.attribute||"") :
      mark.value==="惠" ? /优惠/.test(ticket.attribute||"") : false);
  }
  for (const id of ["paperMiddleCode","paperPrintStation"]) delete $(id).dataset.manual;
  delete $("paperMiddleCode").dataset.rideKey;
  $("paperPrintStation").value="";
  $("linkTicketNumbers").checked=true;
  globalThis.dispatchEvent(new Event("railway-ticket-ride"));
  await RailwayTicketFace.readyStation();
  await RailwayTicketFace.applyPrinted(ticket.printedNumber,ticket.printedSerial);
  drawPostcard();
  const actual=$("postcardTicketNo").value;
  const nextNumber=actual.replace(/\d+$/, digits=>String(BigInt(digits)+1n).padStart(digits.length,"0"));
  return {stem:postcardFilename(),fields:postcardCollectionSnapshot(),nextNumber};
}

function canExportPostcard() {
  return ["postcardFrom", "postcardTo", "postcardTrain", "postcardDate"].every(id => $(id).value.trim());
}

function refreshPostcard() {
  const ready = canExportPostcard();
  for (const id of ["savePostcardCollection", "exportCardFormat", "nextTicket"]) $(id).disabled = !ready;
  $("postcardStatus").textContent = ready ? "" : "填好出发站、到达站、车次和日期，即可收藏或下载。";
  drawPostcard();
}

// This editor uses the numeric ticket series without changing the album's saved original.
function saveAndAdvance() {
  const field = $("postcardTicketNo");
  const match = /^(.*?)(\d+)$/.exec(field.value.trim());
  if (!match) {
    showToast("请先填写以数字结尾的上票号，如 A000109。");
    field.closest("details").open = true;
    field.focus();
    return;
  }
  if (!savePostcardCollection()) return;
  field.value = match[1] + String(BigInt(match[2]) + 1n).padStart(match[2].length, "0");
  field.dispatchEvent(new Event("input"));
  showToast(`已收藏上一张，新票号为 ${field.value}。`);
}

setupPostcardEditor();
$("postcardStyle").dispatchEvent(new Event("change"));
$("nextTicket").onclick = saveAndAdvance;
$("fullTicketQR").onchange = drawPostcard;
$("exportCardFormat").onclick = JourneyKeepsakes.exportFormat;
$("postcardRandomize").addEventListener("click", () => {
  for (const [id, value] of Object.entries({postcardFrom: "北京西", postcardTo: "南昌西", postcardTrain: "G337"})) {
    if (!$(id).value.trim()) $(id).value = value;
  }
  window.dispatchEvent(new Event("railway-ticket-ride"));
  refreshPostcard();
});
renderPostcardCollection();
refreshPostcard();
void PaperTicket.readyFonts().then(drawPostcard);
