// Local field reader used by both mobile apps. Coordinates are in the upright photo.
globalThis.RailwayPaperScan = (() => {
  const compact = value => String(value || "").normalize("NFKC").replace(/\s+/g, "");
  const match = (text, re) => re.exec(text)?.[1] || "";
  const center = line => line.y + line.h / 2;
  const midX = line => line.x + line.w / 2;
  const cleanMarks = text => [...new Set([...text].filter(c => "网学惠孩儿折优现支".includes(c)))].join("");
  const priceType = marks => marks.includes("学") ? "学生票" : marks.includes("惠") ? "优惠票" : "全价票";
  // Normalized 12×12 silhouettes of isolated printed seals (no ticket content).
  const sealShapes=Object.entries({网:"1f839c71e76ebffbd7bfff6f70670e30c0f8",学:"1f830c7ce4f7fffff9c71ffff736e63cc0f8",
    惠:"1f830c666dfbdfbdf9df9fffeff7fe39c0f8"}).map(([mark,hex])=>[mark,[...hex].flatMap(v=>[3,2,1,0].map(i=>parseInt(v,16)>>i&1))]);
  function readSeals(pixels) {
    if (pixels?.length!==8000) return {marks:"",clear:false};
    const ordered=Uint8Array.from(pixels).sort(), background=ordered[6800];
    if (background<80 || ordered[7600]-ordered[400]>205) return {marks:"",clear:false};
    let ambiguous=false; const hits=[];
    for (const delta of [40,59,78]) {
      const ink=Uint8Array.from(pixels,v=>v<background-delta), visited=new Uint8Array(8000);
      for (let i=0;i<ink.length;i++) {
        if (!ink[i] || visited[i]) continue;
        const pending=[i]; visited[i]=1;
        let x0=i%160,x1=x0,y0=Math.floor(i/160),y1=y0;
        for (let j=0;j<pending.length;j++) {
          const p=pending[j],x=p%160,y=Math.floor(p/160);
          x0=Math.min(x0,x); x1=Math.max(x1,x); y0=Math.min(y0,y); y1=Math.max(y1,y);
          for (let yy=Math.max(0,y-1);yy<=Math.min(49,y+1);yy++) {
            for (let xx=Math.max(0,x-1);xx<=Math.min(159,x+1);xx++) {
              const k=yy*160+xx;
              if (ink[k] && !visited[k]) { visited[k]=1;pending.push(k); }
            }
          }
        }
        const w=x1-x0+1,h=y1-y0+1;
        if (x0<12 || x1>147 || y0<1 || y1>=49 || w<16 || w>38 || h<16 || h>38 || Math.abs(1-w/h)>.24) continue;
        const bits=[];
        for (let row=0;row<12;row++) for (let col=0;col<12;col++) {
          let count=0,samples=0;
          for(let y=y0+Math.round(row*h/12);y<y0+Math.round((row+1)*h/12);y++) {
            for(let x=x0+Math.round(col*w/12);x<x0+Math.round((col+1)*w/12);x++) {count+=ink[y*160+x]; samples++;}
          }
          bits.push(count>.43*samples?1:0);
        }
        const scores=sealShapes.map(([mark,shape])=>[mark,shape.reduce((sum,v,k)=>sum+(bits[k]!==v),0)]).sort((a,b)=>a[1]-b[1]);
        if (scores[0][1]<=35 && scores[1][1]-scores[0][1]>=5) hits.push({mark:scores[0][0],x:x0,error:scores[0][1]});
        else if(scores[0][1]<54) ambiguous=true;
      }
    }
    hits.sort((a,b)=>a.error-b.error);
    const chosen=[];
    for(const h of hits) if(!chosen.some(v=>Math.abs(v.x-h.x)<12)) chosen.push(h);
    return {marks:chosen.sort((a,b)=>a.x-b.x).map(h=>h.mark).join(""),clear:!ambiguous||chosen.length>0};
  }
  function dateValue(year, month, day) {
    const d = new Date(Date.UTC(+year, +month - 1, +day));
    return d.getUTCFullYear() === +year && d.getUTCMonth() + 1 === +month && d.getUTCDate() === +day
      ? `${year}-${month.padStart(2,"0")}-${day.padStart(2,"0")}` : "";
  }
  function readDate(t) {
    const d = /((?:19|20)\d{2})(?:年|[-./])?(\d{1,2})(?:月|[-./])(\d{1,2})/.exec(t);
    return d ? dateValue(d[1], d[2], d[3]) : "";
  }
  function readTime(t) {
    const m = /(?:^|\D)([01]?\d|2[0-3]):([0-5]\d)(?!\d)/.exec(t);
    return m ? `${m[1].padStart(2,"0")}:${m[2]}` : "";
  }
  const trainPattern = /(?:^|[^A-Z0-9])([GDCZTKYSLP]\d{1,4}|\d{3,4})(?![A-Z0-9])/;
  const topPattern = /(?:^|[^A-Z0-9])((?:[A-Z]\d{2})?[A-Z]\d{6})(?![A-Z0-9])/;
  const farePattern = /[¥￥Y]\s*(\d{1,5}(?:\s*\.\s*\d{1,2})?)\s*元?|(?:^|[^\d.])(\d{1,5}(?:\s*\.\s*\d{1,2})?)\s*元/;
  const placePattern = /((?:加)?\d{1,3})(?:车厢?|年|軍|軍厢|軍廂)(无座|元座|不对号入座|\d{1,4}(?:号[上中下]铺?|号[A-Za-z]|[A-Za-z]号?|[上中下]铺?|号)?)/;
  const seatPattern = /((?:新空调)?(?:高级软卧|[硬软动]卧代[硬软]座|[硬软动]?卧代[一二]等座|商务座|特等座|[一二]等[座卧]|[硬软动][座卧]|无座|自由席))/;
  function blank() {
    return {from:"",to:"",train:"",date:"",departure:"",ticket:{seatClass:"",coach:"",seat:"",fare:"",basis:"",
      attribute:"",printedMarks:"",paperKind:"",paperUsage:""},identity:"",warnings:[],qrMessage:""};
  }
  function readUsage(t, lines) {
    const ride = lines.find(s=>/^限乘.{1,25}/.test(s));
    const receipt = lines.some(s=>s.includes("仅供报销使用"));
    if (lines.some(s=>s === "退票费")) {
      t.paperKind="退票费凭证"; t.paperUsage=receipt ? "退票费 / 仅供报销使用" : "退票费";
    } else if (ride) {
      t.paperKind="乘车票"; t.paperUsage=ride;
    } else if (receipt) {
      t.paperKind="报销凭证"; t.paperUsage="仅供报销使用";
    }
  }
  const firstValue = (list, fn) => list.map(fn).find(Boolean) || "";
  function consensus(values) {
    const counts = new Map();
    for (const v of values.filter(Boolean)) counts.set(v,(counts.get(v)||0)+1);
    return [...counts.entries()].sort((a,b)=>b[1]-a[1])[0]?.[0] || "";
  }
  let stationSource, latinIndex;
  function station(han, latin) {
    const dict = globalThis.atlasStationTransliterations || {};
    if (Object.hasOwn(dict,han)) return han;
    if (stationSource !== dict) {
      stationSource = dict;
      latinIndex = new Map();
      for (const [name, reading] of Object.entries(dict)) {
        const key=reading.toLowerCase();
        latinIndex.set(key,latinIndex.has(key) ? null : name);
      }
    }
    const name = latinIndex.get(latin.toLowerCase());
    return name || han;
  }
  function fromKeepsake(text) {
    const rows=text.split(/\r?\n/);
    const header=rows.shift(), r=blank(), t=r.ticket;
    if (header==="铁路纪念票") {
      if (rows.pop()!=="https://wongary.github.io/railway-atlas" || (rows.length!==2 && rows.length!==3)) return null;
      const service=/^(\d{4}-\d{2}-\d{2})\s+([A-Z]?\d{1,4})$/.exec(rows[0]);
      const route=/^([^→\n]{1,100}) → ([^→\n]{1,100})$/.exec(rows[1]);
      if (!service || !route || !(r.date=readDate(service[1]))) return null;
      r.train=service[2]; r.from=route[1].trim(); r.to=route[2].trim();
      if (!r.from || !r.to || r.from===r.to) return null;
      if (rows[2] && /^[A-Za-z0-9]{1,100}$/.test(rows[2])) t.printedNumber=rows[2];
      r.qrMessage="已读到纪念票小码，可再拍整张票补齐票面。";
      return r;
    }
    if (header!=="铁路图鉴 · 收藏样张" || rows.length>60) return null;
    const f=new Map();
    for (const row of rows) {
      const m=/^([^：:]{1,9})[：:](.{1,100})$/.exec(row);
      if (m && !f.has(m[1])) f.set(m[1],m[2].trim());
    }
    const get=k=>f.get(k)||"";
    r.date=readDate(get("乘车日期")); r.train=match(get("车次"),/^([A-Z]?\d{1,4})$/);
    r.from=get("出发站"); r.to=get("到达站"); r.departure=readTime(get("发车时间"));
    if (!r.from || !r.to || !r.date || !r.train) return null;
    t.seatClass=get("席别"); t.coach=get("车厢"); t.seat=get("席位");
    t.fare=match(get("票价"),/^[¥￥]?(\d{1,5}(?:\.\d{1,2})?)元?$/);
    t.printedNumber=match(get("上票号"),/^([A-Za-z0-9]{1,100})$/); t.printedSerial=match(get("下票号"),/^(\d{14}[A-Z]\d{6})$/);
    t.printedMarks=cleanMarks(get("标记")); t.attribute=priceType(t.printedMarks);
    readUsage(t,[get("票面用语"),get("补充用语")]);
    if (["乘车票","报销凭证","退票费凭证","中转签证","通票"].includes(get("票种"))) t.paperKind=get("票种");
    t.paperUsage=t.paperUsage||get("票面用语"); r.identity=[get("证件"),get("乘车人")].filter(Boolean).join(" ");
    r.qrMessage="已读取铁道漫游纪念票的文字码。"; return r;
  }
  function readFace(input) {
    const qr=input.qr || {}, result=blank(), t=result.ticket;
    const all=(input.lines || []).map(l=>({...l,s:compact(l.text)}));
    const base=all.filter(l=>!l.region), region=k=>all.filter(l=>l.region===k);
    if (qr.kind && qr.kind!=="none") result.qrMessage=qr.kind==="digits"
      ? `已读到 ${qr.length} 位数字码，仍需识别整张票面。` : "二维码没有可直接导入的票面字段。";
    const dateLine=base.find(l=>/(?:19|20)\d{2}.*[年月日./-]/.test(l.s) && /[:：月]/.test(l.s));
    if (!dateLine) {
      const use=base.filter(l=>/限乘|仅供报销使用|退票费/.test(l.s));
      const stops=base.filter(l=>l.s.endsWith("站") && !/售|检票|进站|交回/.test(l.s)).sort((a,b)=>a.x-b.x);
      if(!use.length || stops.length<2) return {qrMessage:result.qrMessage,warnings:["请拍清整张票，包括车次和日期。"]};
      result.from=match(stops[0].s,/([\u3400-\u9fff·]+)站$/);
      result.to=match(stops.at(-1).s,/([\u3400-\u9fff·]+)站$/);
      result.train=firstValue(base.filter(l=>Math.abs(center(l)-center(stops[0]))<Math.max(stops[0].h,l.h)),
        l=>match(l.s,trainPattern));
      readUsage(t,use.map(l=>l.s));
      result.warnings.push("日期行未读清，可以先核对已读字段。");
      return result;
    }
    const paperSignal=base.some(l=>/仅供报销使用|限乘|退票费|(?:\d{1,2})(?:车|年)(?:无座|\d{1,4}[A-Za-z]?号)/.test(l.s))
      || (base.some(l=>topPattern.test(l.s)) && base.some(l=>farePattern.test(l.s)));
    if (!paperSignal) return {qrMessage:result.qrMessage,warnings:["请拍清整张纸票，包括上票号、发到站和日期行。"]};
    const scale=Math.max(dateLine.h,0.012), cy=center(dateLine), dx=dateLine.x, dw=dateLine.w;
    const above=base.filter(l=>center(l)<cy-0.65*scale && center(l)>cy-4.9*scale).sort((a,b)=>a.x-b.x);
    const trainLines=above.filter(l=>!/[：:]/.test(l.s) && !topPattern.test(l.s) &&
      (l.s.includes("站") || (midX(l)>dx+dw*0.60 && midX(l)<dx+dw*1.25)));
    const trainIn=l=>match(l.text.trim().toUpperCase(),trainPattern);
    const serviceReads=[...region("serviceInk"),...region("service")].map(trainIn).filter(Boolean);
    result.train=consensus([...serviceReads,...trainLines.map(trainIn)]);
    // A legible prefix in a second reading distinguishes Z112 from a numeric 2112.
    const prefixed=[...serviceReads,...trainLines.map(trainIn)].find(v=>/^[A-Z]/.test(v) && v.slice(1)===result.train.slice(1));
    if (prefixed) result.train=prefixed;
    const stationBand=above.filter(l=>l.s.includes("站") && !/检票|候车|售|进站|出站/.test(l.s));
    const stationY=stationBand.length ? stationBand.reduce((a,l)=>a+center(l),0)/stationBand.length : cy-2.6*scale;
    const stationLines=above.filter(l=>Math.abs(center(l)-stationY)<Math.max(scale*0.83,l.h*0.52) &&
      !/检票|候车/.test(l.s));
    const parts=stationLines.map(l=>l.s).join("").split(/(?:[GDCZTKYSLP]?\d{3,4}|[GDCZTKYSLP]\d{1,2})(?!\d)/i);
    const names=stationLines.map(l=>l.s).join("").match(/[\u3400-\u9fff·]{1,15}站/g)||[];
    function nameAt(index) {
      const side=parts.length>=2 ? (index===0?parts[0]:parts.at(-1)) : "";
      const han=match(side,/([\u3400-\u9fff·]{1,15})站/) || (names[index]||"").replace(/站$/,"");
      const latin=above.find(l=>(index===0 ? midX(l)<dx+dw*.68 : midX(l)>dx+dw*1.12) &&
        center(l)>stationY && /^[a-z][a-z0-9'’]+$/i.test(l.s))?.s || "";
      return station(han,latin);
    }
    result.from=nameAt(0); result.to=nameAt(1);
    // Old numeric trains remain valid. Suggest an optical alternative only if both
    // printed stations occur, in order, on that service and not on the numeric one.
    const directory=globalThis.atlasRailDirectory;
    if (/^2\d{2,3}$/.test(result.train) && result.from && result.to && directory) {
      const possible="Z"+result.train.slice(1);
      const origin=directory.names.indexOf(result.from), destination=directory.names.indexOf(result.to);
      const serves=code=>origin>=0 && destination>=0 && directory.trains.some(row=>{
        if(row[0]!==code) return false;
        const stops=row[2].map(s=>s[0]), a=stops.indexOf(origin);
        return a>=0 && stops.indexOf(destination,a+1)>a;
      });
      if(!serves(result.train) && serves(possible)) {
        result.warnings.push(`车次首字模糊，读作 ${result.train}；本机站表中 ${possible} 经停这两站，请对照原票。`);
        result.train=possible;
      }
    }
    const dates=[...region("date"),dateLine]; result.date=firstValue(dates,l=>readDate(l.s));
    if (!result.date) {
      const original=/((?:19|20)\d{2})年\d{3}月(\d{1,2})日/.exec(dateLine.s);
      if (original) result.date=firstValue(region("dateLatin"),l=>{
        const d=/((?:19|20)\d{2})\D*(\d{2})\D+(\d{2})\D/.exec(l.text);
        return d && d[1]===original[1] && +d[3]===+original[2] ? dateValue(d[1],d[2],d[3]) : "";
      });
    }
    result.departure=firstValue(dates,l=>readTime(l.s));
    const sameRow=base.filter(l=>Math.abs(center(l)-cy)<scale*.85 && midX(l)>dx+dw*.85);
    const candidates=[...region("place"),...sameRow].map(l=>placePattern.exec(l.s)).filter(Boolean);
    t.coach=candidates[0]?.[1]||"";
    const seatCandidates=candidates.map(m=>m[2].replace("元座","无座"));
    const seatLatin=region("seatLatin").map(l=>match(l.s,/(?:[#¥车年]|^\d{2}\W)(\d{1,2}[ACDFB])(?:[^A-Za-z]|$)/i)).filter(Boolean);
    const fareRow=base.filter(l=>center(l)>cy+.48*scale && center(l)<cy+2.25*scale);
    t.seatClass=firstValue(fareRow,l=>match(l.s.replace("便卧代","硬卧代"),seatPattern));
    const letterSeat=seatCandidates.find(v=>/\d[A-F]号?$/.test(v)) || seatLatin[0];
    t.seat=letterSeat && /[等商务特]座/.test(t.seatClass) ? letterSeat.replace(/号?$/,"号") : (seatCandidates[0]||"");
    if(t.seatClass.includes("代")) t.seat=seatCandidates.find(s=>/号[A-Za-z]$/.test(s))||t.seat;
    if (/^\d{3}号?$/.test(t.seat) && /[等商务特]座/.test(t.seatClass)) {
      t.seat=""; result.warnings.push("座位末位可能是字母，请看原票。");
    }
    t.fare=firstValue([...region("fare"),...fareRow.filter(l=>midX(l)<dx+dw*.67)],l=>{
      const m=farePattern.exec(l.s); return m ? m[1]||m[2] : "";
    });
    const marks=[...region("marks"),...fareRow.filter(l=>midX(l)>dx+dw*.54 && midX(l)<dx+dw*1.18)];
    const seals=readSeals(input.markPixels);
    t.printedMarks=cleanMarks(marks.map(l=>l.s).filter(s=>s.length<=6).join("")+seals.marks);
    if (t.printedMarks || (t.fare && t.seatClass && seals.clear)) t.attribute=priceType(t.printedMarks);
    const usage=base.filter(l=>center(l)>cy+scale && midX(l)<dx+dw*1.1).map(l=>l.s);
    readUsage(t,usage);
    const serial=firstValue(base.filter(l=>center(l)>cy+2*scale),l=>match(l.s,/(?:^|\D)(\d{14}[A-Z]\d{6})(?!\d)/));
    const header=base.filter(l=>center(l)<stationY && midX(l)<dx+dw*.65);
    function number(l) {
      const raw=l.s.replace(/^([A-Z])([O0-9]{6})(?=[^A-Z0-9]|$)/,(_,a,d)=>a+d.replace(/O/g,"0"));
      return match(raw,topPattern);
    }
    t.printedNumber=firstValue([...header,...region("header")],number);
    if (serial) {
      t.printedSerial=serial;
      if (t.printedNumber && !t.printedNumber.endsWith(serial.slice(-7))) result.warnings.push("上下票号末七位不同，请核对。");
    }
    const idLines=base.filter(l=>center(l)>cy+2*scale && midX(l)<dx+dw*1.54);
    const identities=[];
    for (const group of [idLines,region("identity")]) {
      const start=group.find(l=>/\d{5,}/.test(l.s) && !/\d{14}[A-Z]\d{6}|热线|电话|请到|广告/.test(l.s));
      if (!start) continue;
      const row=group.filter(l=>Math.abs(center(l)-center(start))<=scale*.63).sort((a,b)=>a.x-b.x);
      const raw=row.map(l=>l.s).join("").replace(/[＊•✱]/g,"*").replace(/(?<=\*|[0-9])([キ半本¥])(?=\*)|(?<=\*)([キ半本¥])(?=\*|\d)/g,"*");
      const m=/([A-Z]?\d{5,}(?:\*+[\dXx*]{3,9}|[\dXx]{4,12}))([\u3400-\u9fff·]{2,10})$/.exec(raw);
      if (m) identities.push(m[1]+" "+m[2]);
    }
    // Prefer a complete printed identity over a partial line when two readings differ.
    result.identity=consensus(identities.filter(v=>/^[0-9X*]{18} /.test(v))) || consensus(identities);
    if(result.identity && /^(?:\d{5,})\*+/.test(result.identity) && !/^[0-9X*]{18} /.test(result.identity))
      result.warnings.push("证件号有字符未读清，请对照原票。");
    return result;
  }
  function read(input) {
    const qr=input.qr;
    const coded=qr?.kind==="keepsake" && typeof qr.ticketText==="string" ? fromKeepsake(qr.ticketText) : null;
    const face=readFace(input);
    if (!coded) {
      checkNumber(face, qr);
      return face.ticket ? finish(face) : face;
    }
    if (face.ticket) {
      const conflict=["from","to","date","train"].some(key=>face[key] && coded[key] && face[key]!==coded[key]);
      if (conflict) {
        face.qrMessage="二维码与票面的行程不同，已列出票面读数，请对照原票。";
        return finish(face);
      }
      for (const key of ["departure","identity"]) if (!coded[key]) coded[key]=face[key];
      for (const [key,value] of Object.entries(face.ticket)) if (!coded.ticket[key]) coded.ticket[key]=value;
      if (coded.ticket.printedMarks) coded.ticket.attribute=priceType(coded.ticket.printedMarks);
      coded.warnings.push(...face.warnings);
    }
    return finish(coded);
  }
  function checkNumber(face, qr) {
    if (qr?.kind === "multiple") {
      face.qrMessage = "画面里有多个二维码，请单独拍一张票核对票号。";
      return;
    }
    if (qr?.kind !== "digits" || qr.length !== 144 || !/^[0-9]{8}$/.test(qr.numberPrefix || "")) return;
    const letter = Number(qr.numberPrefix.slice(0, 2));
    if (letter > 25) return;
    const candidate = String.fromCharCode(65 + letter) + qr.numberPrefix.slice(2);
    const printed = face.ticket?.printedNumber;
    if (!printed) {
      face.qrMessage = `144 位数字码给出的票号候选为 ${candidate}。请对照左上红字，其他字段需拍整张票。`;
      return;
    }
    if (printed.slice(-7) === candidate) {
      face.numberCheck = "match";
      face.qrMessage = printed.length === 7 ? `票面与二维码的票号一致，均为 ${candidate}。`
        : `票面上票号末七位 ${candidate} 与二维码一致。`;
    } else {
      face.numberCheck = "conflict";
      face.qrMessage = `票面读作 ${printed}，二维码的候选为 ${candidate}。`;
      face.warnings.push("上票号有两种读数，请对照左上红字。");
    }
  }
  function finish(r) {
    const t=r.ticket;
    const fields={"上票号":t.printedNumber,"发站":r.from,"到站":r.to,"车次":r.train,"日期":r.date,"发车时间":r.departure,
      "车厢":t.coach,"席位":t.seat,"票价":t.fare,"席别":t.seatClass,"票种":t.paperKind,"票面用语":t.paperUsage,"身份行":r.identity,"票价属性":t.attribute};
    const missing=Object.keys(fields).filter(k=>!fields[k]);
    if (missing.length) r.warnings.push("请核对或补填"+missing.join("、")+"。");
    return r;
  }
  return {read,priceType,cleanMarks,readSeals};
})();
