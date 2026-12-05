(function () {
  "use strict";
  const {seats, codes, digits, metrics, print, letters} = globalThis.TicketStockCatalog;
  const byID = id => document.getElementById(id);
  const fontFamilies = print.families;
  let loadedFaces;
  function readyFonts() {
    if (!document.fonts) return Promise.resolve();
    return loadedFaces ??= Promise.all([
      ["AtlasTicketSong","站"],["AtlasTicketHei","站"],["RailSpecimenTrain","G45"],
      ["RailSpecimenBody","08:38"],["RailSpecimenFare","¥"]
    ].map(([name,probe])=>document.fonts.load(`16px "${name}"`,probe))).catch(error=>{
      loadedFaces=undefined; throw error;
    });
  }
  const key = "railway-atlas-paper-type-v1";
  const defaultNotices = ["买票请到12306 发货请到95306", "中国铁路祝您旅途愉快"];
  const notices = {
    classic: defaultNotices,
    refund: ["报销凭证 遗失不补", "退票改签请交回车站"],
    ferry: ["温馨提示：本次列车途经琼州海峡，特殊季节遇台风等恶劣天气，", "轮渡可能停航，敬请关注天气预报。"]
  };
  const prefs = {family:"classic", customFont:"", overrides:{}, bottomInk:"tall"};
  try {
    const saved = JSON.parse(localStorage.getItem(key));
    if (saved && (fontFamilies[saved.family] || saved.family === "custom")) {
      prefs.family = saved.family;
      prefs.customFont = String(saved.customFont || "").slice(0,80);
      prefs.bottomInk = saved.bottomInk === "compact" ? "compact" : "tall";
      for (const [id,loops] of Object.entries(saved.overrides || {})) {
        if (/^(body|train)[0-9]$/.test(id) && Array.isArray(loops) && loops.length <= 12 &&
            loops.every(loop=>Array.isArray(loop) && loop.length >= 3 && loop.length <= 512 &&
              loop.every(p=>Array.isArray(p) && p.length===2 && p.every(n=>Number.isFinite(n)&&Math.abs(n)<=150))))
          prefs.overrides[id] = loops;
      }
    }
  } catch {}
  function family(role = "body") {
    let key = role === "station" && prefs.family === "classic" ? "station" :
      role === "body" || role === "station" ? prefs.family : role;
    const names = key === "custom" ? [prefs.customFont, ...fontFamilies.classic] : fontFamilies[key];
    return names.filter(Boolean).map(name => `"${name.replace(/["\\\r\n]/g,"")}"`)
      .concat(["station","hei","core","punctuation"].includes(key) ? "sans-serif" : "serif").join(",");
  }
  const outline = (group,digit) => prefs.overrides[group+digit] || globalThis.RailSpecimenEditor?.[group]?.[digit] || digits[group][digit];
  function specimen(field,c) {
    if(field==="trainCode" && /^[0-9CDGKZ]$/.test(c)) return "RailSpecimenTrain";
    if(field==="fareSign" && /^[¥￥]$/.test(c)) return "RailSpecimenFare";
    if((field==="time" && /^[0-9:]$/.test(c)) || (field==="seat" && /^[0-9ACDF]$/.test(c)) ||
      (["year","month","day","coach","fare","fraction","identity"].includes(field) && /^[0-9]$/.test(c))) return "RailSpecimenBody";
  }
  function path(ctx, loops) {
    ctx.beginPath();
    for (const loop of loops) {
      loop.forEach(([x,y],i)=>i ? ctx.lineTo(x,y) : ctx.moveTo(x,y));
      ctx.closePath();
    }
  }
  // Each span owns its typeface, baseline and digit tracking. Measure once and
  // position the complete row, including the small station suffix, as a unit.
  function row(ctx,value,x,y,size,width,align,color) {
    const spans = Array.isArray(value) ? value : [{text:value}];
    const glyphs = [];
    ctx.save();
    ctx.fillStyle = color;
    ctx.textAlign = "left"; ctx.textBaseline = "alphabetic";
    let total = 0;
    for (const {text,role="body",factor=1,rise=0,field="",gap=0} of spans) {
      const chars = Array.from(String(text ?? ""));
      if (!chars.length) continue;
      const em = size * factor;
      total += gap * size;
      const group = role === "train" ? "train" : "body";
      const m = metrics[group];
      const track = (print.tracking[field] || 0) * em;
      if(role==="body" && !field){
        const font=`400 ${em}px ${family(role)}`;ctx.font=font;
        glyphs.push({c:chars.join(""),font,x:total,y:-rise*size,glyphScale:1});
        total+=ctx.measureText(chars.join("")).width;continue;
      }
      chars.forEach((c,i) => {
        const sf=specimen(field,c);
        if(sf){
          const font=`400 ${em}px "${sf}",${family(role==="train"?"times":"body")}`;
          ctx.font=font;
          const slot=ctx.measureText(c).width;
          const usePath=/^[0-9]$/.test(c) && !!prefs.overrides[group+c];
          glyphs.push({c,font,em,group,m,usePath,glyphScale:usePath?slot/(em*m.advance[Number(c)]):1,x:total,y:-rise*size});
          total+=slot+(i+1<chars.length?track:0);return;
        }
        if(field==="trainCode" && Object.hasOwn(letters,c)) {
          const g=letters[c], h=em*1.04;
          glyphs.push({service:g,em:h,x:total+h*g.origin,y:-rise*size+h*g.baseline});
          total+=h*g.advance+(i+1<chars.length?track:0);return;
        }
        const digit = /^[0-9]$/.test(c);
        const usePath = digit && (["body","train"].includes(role) || prefs.overrides[group+c]);
        const punctuation = field && ".:".includes(c);
        const face = family(punctuation ? "punctuation" : role === "train" ? "times" : role);
        const letterSize = field === "seat" && /^[A-Z]$/i.test(c) ? print.seatLetterSize :
          (field === "trainCode" && /^[A-Z]$/i.test(c) ? .96 : 1);
        const font = `400 ${em*letterSize}px ${face}`;
        ctx.font = font;
        const widthScale = field === "serialNumber" ? (prefs.bottomInk === "compact" ? .98 : .76) : 1;
        const vectorSlot = digit && ["train","body"].includes(role);
        const slot = field === "time" && c === ":" ? em*.24 :
          (vectorSlot || punctuation) ? em * m.advance[digit ? Number(c) : 0] : ctx.measureText(c).width;
        const squeeze = digit && field === "trainCode" ? .94 : digit && ["time","identity"].includes(field) ? .93 : 1;
        const glyphScale = usePath && !vectorSlot ? widthScale*slot/(em*m.advance[Number(c)]) : widthScale*squeeze;
        const offset = punctuation ? (slot - ctx.measureText(c).width)/2 : (1-squeeze)*slot/2;
        glyphs.push({c,font,em,group,m,usePath,glyphScale,x:total + offset*widthScale,y:-rise*size});
        total += slot*widthScale + (i + 1 < chars.length ? track : 0);
      });
    }
    const scale = Math.min(1,width/Math.max(total,1));
    ctx.translate(x-(align==="center" ? total*scale/2 : align==="right" ? total*scale : 0),y);
    ctx.scale(scale,1);
    for (const g of glyphs) {
      ctx.save();
      ctx.translate(g.x,g.y);
      if(g.service) {
        ctx.scale(g.em*g.service.scale,g.em*g.service.scale);path(ctx,g.service.loops);ctx.fill("evenodd");ctx.restore();continue;
      }
      ctx.scale(g.glyphScale,1);
      if (g.usePath) {
        ctx.translate(g.em*g.m.origin[Number(g.c)], g.em*g.m.baseline);
        ctx.scale(g.em*g.m.scale,g.em*g.m.scale);
        path(ctx,outline(g.group,g.c)); ctx.fill("evenodd");
      } else {
        ctx.font=g.font; ctx.fillText(g.c,0,0);
      }
      ctx.restore();
    }
    ctx.restore();
    return total * scale;
  }
  const unit = (text,gap=.07) => ({text,factor:.59,rise:.16,gap});
  const seatText = (text,gap=0) => ({text,factor:print.seatTextSize,rise:print.seatTextRise,gap});

  function paperPlace(car, input, seatClass = "") {
    const raw = String(input ?? "").trim();
    const value = raw.normalize("NFKC").replace(/\s+/gu,"").replace(/^'/u,"");
    let coach = String(car ?? "").normalize("NFKC").replace(/\s+/gu,"").replace(/车厢?$/u,"");
    if (/^\d{1,2}$/.test(coach)) coach = coach.padStart(2,"0");
    const spans = [];
    if (coach) {
      const added = coach.startsWith("加");
      if (added) spans.push(seatText("加"));
      const number = added ? coach.slice(1) : coach;
      if (number) spans.push({text:number,field:"coach"});
      spans.push(unit("车"));
    }
    const gap = coach ? .31 : 0;
    function literal(label) {
      if (label) spans.push(/^[^\x00-\x7f]+$/u.test(label) ? seatText(label,gap) : {text:label,gap});
      return {coach,label,line:(coach ? coach+"车" : "")+label,spans};
    }
    function numbered(digits,width,letterBefore="",after="") {
      const number = String(Number(digits)).padStart(width,"0")+letterBefore;
      const sign = after ? seatText("号") : unit("号");
      spans.push({text:number,field:"seat",gap}, sign);
      if (after) spans.push(/^[A-Z]$/.test(after) ? {text:after,field:"seat"} : seatText(after));
      const label = number+"号"+after;
      return {coach,label,line:(coach ? coach+"车" : "")+label,spans};
    }
    let match = /^(\d{1,3})号([A-Za-z])$/.exec(value);
    if (match && +match[1]) return numbered(match[1],3,"",match[2].toUpperCase());
    match = /^(\d{1,3})([A-Za-z])号?$/.exec(value);
    if (match && +match[1]) return /[a-z]/.test(match[2])
      ? numbered(match[1],3,"",match[2].toUpperCase()) : numbered(match[1],2,match[2]);
    match = /^(\d{1,3})号?([上中下])铺?$/u.exec(value);
    if (match && +match[1]) return numbered(match[1],3,"",match[2]+"铺");
    match = /^([上中下])铺(\d{1,3})号?$/u.exec(value);
    if (match && +match[2]) return numbered(match[2],3,"",match[1]+"铺");
    match = /^([上中下])铺?$/u.exec(value);
    if (match) return literal(match[1]+"铺");
    match = /^(\d{1,4})(号?)$/u.exec(value);
    if (match && +match[1]) {
      const level = {"1":"下铺","2":"中铺","3":"上铺"}[match[1].at(-1)];
      if (/卧|双软/u.test(seatClass) && !seatClass.includes("代") && !match[2] && +match[1]>=11 && level)
        return numbered(match[1].slice(0,-1),3,"",level);
      if (match[1].length<=3) return numbered(match[1],3);
    }
    return literal(raw);
  }
  function seatOptions(name) {
    const entry=seats.find(s=>s[1]===name), type=entry?.[2];
    const numbers=(n,w=2)=>Array.from({length:n},(_,i)=>String(i+1).padStart(w,"0"));
    if (type==="standing") return ["无座"];
    if (type==="free") return ["不对号入座"];
    let options;
    if (entry?.[0]==="卧代座") {
      options=numbers(40,3).flatMap(n=>Array.from("abcdef",letter=>n+letter)).concat(numbers(128,3));
    } else if (["two","three"].includes(type)) {
      const levels=type==="three"?["上铺","中铺","下铺"]:["上铺","下铺"];
      options=numbers(40).flatMap(n=>levels.map(l=>n+l));
    } else if (type==="room" || type==="roomBerth") {
      options=numbers(24).flatMap(n=>type==="room" ? [n+"包厢"] : [n+"包厢",n+"上铺",n+"下铺"]);
    }
    else if (type==="compartmentSeat") options=numbers(16).flatMap(n=>["A","B","C","D","F"].map(c=>n+c));
    else if (["first","second","business"].includes(type)) {
      const letters={first:"ACDF",second:"ABCDF",business:"ACF"}[type];
      options=numbers(32).flatMap(n=>Array.from(letters,c=>n+c));
    } else options=numbers(128,3);
    return [...options,"不对号入座","无座"];
  }
  function searchSeats(raw) {
    const query=raw.normalize("NFKC").trim().toLowerCase(), terms=query.split(/\s+/);
    const exact=codes[query.toUpperCase()] || query;
    const rank=s=>s[1]===exact?0:s[3].toLowerCase().split(" ").includes(query)?1:2;
    return seats.filter(s=>s[1]===exact || terms.every(term=>[s[0],s[1],s[3]].join(" ").toLowerCase().includes(term)))
      .sort((a,b)=>rank(a)-rank(b));
  }
  function setupSeatSearch(selectClass) {
    const select=byID("postcardSeatClass"), search=byID("ticketSeatSearch"), results=byID("ticketSeatResults");
    const groups=new Map();
    for(const [group,name] of seats) {
      if(!groups.has(group)) {
        const tag=document.createElement("optgroup"); tag.label=group; groups.set(group,tag);
      }
      groups.get(group).append(new Option(name,name));
    }
    select.replaceChildren(...groups.values(),new Option("其他（手填）","__other"));
    function pick(value) {
      select.value=value;
      if (value==="__other") byID("postcardSeatClassOther").value=search.value.trim();
      selectClass(); search.value=""; results.replaceChildren();
    }
    search.oninput=()=>{
      results.replaceChildren();
      if(!search.value.trim()) return;
      for(const [,name] of searchSeats(search.value)) {
        const button=document.createElement("button"); button.type="button"; button.className="text-button";
        button.textContent=name; button.onclick=()=>pick(name); results.append(button);
      }
      if (!results.childElementCount) {
        const button=document.createElement("button"); button.type="button"; button.textContent="采用自填席别";
        button.onclick=()=>pick("__other"); results.append(button);
      }
    };
    search.onkeydown=e=>{if(e.key==="Enter" && results.firstElementChild){e.preventDefault();results.firstElementChild.click();}};
  }
  function mask(value, doc) {
    const chars=Array.from(String(value || "").trim().replace(/[\s-]/g,""));
    if(!chars.length) return "";
    const resident=doc==="JM" || (!doc && /^(?:\d{15}|\d{17}[\dXx])$/.test(chars.join("")));
    if(resident && chars.length>=14) chars.splice(10,4,"*","*","*","*");
    else chars.fill("*",Math.max(0,chars.length-2));
    return chars.join("");
  }
  const travelKind = kind => ["乘车票","通票","中转签证"].includes(kind);
  function setupFonts(redraw) {
    const canvas=byID("ticketDigitCanvas"), group=byID("ticketDigitGroup"), digit=byID("ticketDigit");
    const font=byID("ticketBodyFont"), custom=byID("ticketCustomFont");
    font.value=prefs.family; custom.value=prefs.customFont; custom.hidden=font.value!=="custom";
    for(let i=0;i<10;i++)digit.add(new Option(String(i),String(i)));
    const loops=()=>outline(group.value,digit.value);
    let selected=[0,0], dragging=false;
    function paint() {
      const svg = "http://www.w3.org/2000/svg";
      const outlinePath = document.createElementNS(svg, "path");
      const contours = loops();
      outlinePath.setAttribute("d", contours.map(loop => "M"+loop.map(point=>point.join(" ")).join(" L")+" Z").join(" "));
      outlinePath.setAttribute("fill", "#273b48");
      outlinePath.setAttribute("fill-rule", "evenodd");
      const nodes = [outlinePath];
      contours.forEach((loop,j)=>loop.forEach(([x,y],i)=>{
        const handle=document.createElementNS(svg,"circle");
        const active=selected[0]===j && selected[1]===i;
        handle.setAttribute("cx",x);handle.setAttribute("cy",y);
        handle.setAttribute("r",active?"2.15":"1.15");
        handle.setAttribute("fill",active?"#db6900":"#39a7a1");
        nodes.push(handle);
      }));
      canvas.replaceChildren(...nodes);
    }
    function persist() {
      try {localStorage.setItem(key,JSON.stringify(prefs));}
      catch {byID("ticketFontStatus").textContent="浏览器未能保存字体设置";}
      redraw();
    }
    function point(e) {
      const r=canvas.getBoundingClientRect();
      return [(e.clientX-r.left)*100/r.width-10,(e.clientY-r.top)*112/r.height-6];
    }
    function move(x,y) {
      const id=group.value+digit.value;
      const customLoops=prefs.overrides[id] ||= structuredClone(loops());
      customLoops[selected[0]][selected[1]]=[Math.max(0,Math.min(80,Math.round(x))),Math.max(0,Math.min(100,Math.round(y)))];
      paint();
    }
    canvas.onpointerdown=e=>{
      let nearest=Infinity;const [x,y]=point(e);
      loops().forEach((loop,j)=>loop.forEach(([a,b],i)=>{
        const ds=(x-a)**2+(y-b)**2;if(ds<nearest){nearest=ds;selected=[j,i];}
      }));
      canvas.focus();canvas.setPointerCapture(e.pointerId);dragging=true;paint();
    };
    canvas.onpointermove=e=>{if(dragging)move(...point(e));};
    canvas.onlostpointercapture=()=>{if(dragging){dragging=false;persist();}};
    canvas.onkeydown=e=>{
      const delta={ArrowLeft:[-1,0],ArrowRight:[1,0],ArrowUp:[0,-1],ArrowDown:[0,1]}[e.key];
      if(!delta)return;e.preventDefault();const [x,y]=loops()[selected[0]][selected[1]];
      move(x+delta[0],y+delta[1]);persist();
    };
    digit.onchange=group.onchange=()=>{selected=[0,0];paint();};
    byID("ticketDigitReset").onclick=()=>{delete prefs.overrides[group.value+digit.value];selected=[0,0];paint();persist();};
    font.onchange=()=>{prefs.family=font.value;custom.hidden=font.value!=="custom";persist();};
    custom.oninput=()=>{prefs.customFont=custom.value;persist();};
    const bottom = byID("ticketBottomInk");
    bottom.value=prefs.bottomInk; bottom.onchange=()=>{prefs.bottomInk=bottom.value;persist();};
    paint();
  }
  globalThis.PaperTicket={seatOptions,paperPlace,unit,seatText,searchSeats,setupSeatSearch,setupFonts,readyFonts,row,family,mask,travelKind,notices,defaultNotices,
    serialSize:()=>prefs.bottomInk === "compact" ? .82 : 1};
})();
