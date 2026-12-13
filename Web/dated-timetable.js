/* Historical edition lookup. Only the public edition is fetched; the train query stays in this tab. */
(() => {
  "use strict";
  const $=s=>document.getElementById(s), form=$("datedTimetableForm");
  if(!form) return;
  const input=$("datedTimetableNumber"), date=$("datedTimetableDay"), status=$("datedTimetableStatus"),
    out=$("datedTimetableResults"), load=$("datedTimetableLoad"), file=$("datedTimetableFile");
  const iso=d=>/^\d{4}-\d{2}-\d{2}$/.test(d)&&Number.isFinite(Date.parse(d+"T00:00:00Z")) &&
    new Date(d+"T00:00:00Z").toISOString().slice(0,10)===d;
  const clock=m=>!Number.isSafeInteger(m)||m<0?"—":(m>=1440?(m<2880?"次日":`第${1+Math.floor(m/1440)}天`)+" ":"")+
    String(Math.floor(m/60)%24).padStart(2,"0")+":"+String(m%60).padStart(2,"0");
  const url=e=>`https://raw.githubusercontent.com/undef-i/CRTransfer/${e.commit}/data/rdat.json`;
  const mirror=e=>`https://cdn.jsdelivr.net/gh/undef-i/CRTransfer@${e.commit}/data/rdat.json?atlas=complete`;
  const cacheName="railway-atlas-timetable-editions-v1";
  const calStatus=$("datedCalendarStatus"),calOut=$("datedCalendarResults");
  let editions, work=0, current=null, pending=null, calWork=0, calendar=null, reference=null, transport=null;
  function reset(){ ++work;++calWork;transport?.abort();pending=null;calendar=null;reference=null;out.replaceChildren();calOut.replaceChildren();calStatus.textContent="";
    status.textContent="";load.hidden=true;file.value=""; }
  async function catalog(){
    if(!editions) editions=fetch("./data/timetable-editions.json").then(r=>{
      if(!r.ok)throw Error("未能读取版次目录。");return r.json();
    }).catch(e=>{editions=null;throw e;});
    return editions;
  }
  async function unpack(e,buffer) {
    if(buffer.byteLength!==e.bytes) throw Error("文件大小与所选版次不符。");
    const digest=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",buffer)),v=>v.toString(16).padStart(2,"0")).join("");
    if(digest!==e.sha256)throw Error("文件校验未通过；请按所示版次选择 rdat.json。");
    const raw=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(buffer));
    if(!Array.isArray(raw.t)) throw Error("未找到时刻表。");
    const index=new Map();
    for(const t of raw.t) {
      const names=new Set([t.tn,...RailLibrary.trainNames(t.tn)]);
      for(const n of names){if(!index.has(n))index.set(n,[]);index.get(n).push(t);}
    }
    return {day:e.day,index};
  }
  function tableRows(root,rows){
    for(const t of rows){
      const keys=t.s.map(s=>DatedCalendar.stationKey(s.n)),labels=StationCatalog.stopLabels(keys);
      const head=document.createElement("strong");head.textContent=`${t.tn}　${keys[0]} → ${keys.at(-1)}`;
      const table=document.createElement("table"), caption=table.createCaption(),tbody=table.createTBody();
      caption.textContent="站序、到点和开点";const header=table.createTHead().insertRow();
      for(const v of ["序","车站","到站","发车"]){const c=document.createElement("th");c.scope="col";c.textContent=v;header.append(c);}
      t.s.forEach((s,i)=>{
        const r=tbody.insertRow();
        for(const x of [i+1,labels[i],i?clock(s.a):"—",i<t.s.length-1?clock(s.d):"—"])r.insertCell().textContent=x;
      });
      root.append(head,table);
    }
  }
  function compare(){
    $("datedSourceConflict")?.remove();
    if(!calendar?.rows.length||!reference?.length)return;
    const key=DatedCalendar.stationKey;
    if(reference.some(t=>!calendar.rows.some(c=>key(t.s[0].n)===key(c.s[0].n)&&key(t.s.at(-1).n)===key(c.s.at(-1).n)))){
      const p=document.createElement("p");p.id="datedSourceConflict";
      p.textContent="快照中的起终点与当日排图不同，请分开查看。";out.prepend(p);
    }
  }
  function render(e,number,data){
    out.replaceChildren();load.hidden=true;
    const rows=[...new Set([number,...RailLibrary.trainNames(number)].flatMap(n=>data.index.get(n)||[]))];
    status.textContent=`CRTransfer ${e.day} 版 · `+(rows.length?`${rows.length} 份参考时刻。`:`未收录 ${number}，没有改用其他版次。`);
    reference=rows;tableRows(out,rows);compare();
  }
  async function daily(day,number){
    const token=++calWork;calendar=null;calOut.replaceChildren();calStatus.textContent="正在查当日排图…";
    try{
      let data=await DatedCalendar.read(day,number,m=>{if(token===calWork)calStatus.textContent=m;});
      if(!data.covered&&typeof RailPaths!=="undefined")data=await RailPaths.datedCalls(number,day);
      if(token!==calWork)return;
      calendar=data;
      if(!data.covered){calStatus.textContent="日期不在已收录的历史及随站表排图范围内。";return;}
      calStatus.textContent=data.rows.length?`${day} 始发 · ${data.rows.length} 份排图时刻（非实绩）。`:"这期排图没有找到该日的记录；不能据此判断停运。";
      for(const row of data.rows){
        const p=document.createElement("p");p.textContent=data.gtfs?"GTFS 日历收录该始发日。":row.explicit?"日期规则与所选日相符。":"该版按每日排图，具体开行仍可核对。";
        calOut.append(p);tableRows(calOut,[row]);
      }
      const link=document.createElement("a");link.href=data.source;link.textContent=data.gtfs?`来源：China Railway GTFS · Jeremy Gao（随站表 ${data.base} 版）`:`来源：${data.base} 调图`;link.target="_blank";link.rel="noopener noreferrer";calOut.append(link);
      compare();
    }catch(err){if(token===calWork)calStatus.textContent=err.message||"排图暂时无法读取。";}
  }
  async function query(method,blob) {
    const token=++work;
    transport?.abort();const controller=new AbortController();transport=controller;
    load.hidden=true;out.replaceChildren();pending=null;
    const number=input.value.normalize("NFKC").trim().toUpperCase(),day=date.value;
    if(!iso(day)||! /^(?:[A-Z]{0,3}\d{1,6}[A-Z]?)(?:\/[A-Z]{0,3}\d{1,6}[A-Z]?){0,5}$/.test(number)) {reset();status.textContent="请填写有效的始发日和完整车次。";return;}
    if(!method){reference=null;void daily(day,number);}
    try {
      const best=(await catalog()).map(e=>[Math.abs(Date.parse(e.day)-Date.parse(day))/86400000,e])
        .filter(([n])=>n<=14).sort((a,b)=>a[0]-b[0]||a[1].day.localeCompare(b[1].day))[0];
      if(token!==work)return;
      if(!best){status.textContent="所选日期前后 14 天没有收录的版次；不能据此判断停运。";return;}
      const e=best[1];
      if(current?.day===e.day){render(e,number,current);return;}
      const cache=await globalThis.caches?.open(cacheName).catch(()=>null);
      let response=cache && await cache.match(url(e)),buffer,prepared;
      if(token!==work)return;
      if(!response&&!method){
        pending=e;load.hidden=false;
        load.textContent=`读取 ${e.day} 版（${(e.bytes/1048576).toFixed(1)} MiB）`;
        status.textContent="首次从公共镜像或上游读取该版，也可在下方选择已下载的 rdat.json。车次与日期不会发给上游。";return;
      }
      status.textContent=`正在核对 ${e.day} 版…`;
      if(response||method==="file"){
        if(method==="file"&&blob.size!==e.bytes)throw Error("文件大小与所选版次不符。");
        buffer=await (response||new Response(blob)).arrayBuffer();
        try{prepared=await unpack(e,buffer);}
        catch(err){if(response&&cache)await cache.delete(url(e));throw err;}
      }else{
        for(const endpoint of [mirror(e),url(e)]){
          if(token!==work)return;
          const hop=new AbortController(),cancel=()=>hop.abort();
          controller.signal.addEventListener("abort",cancel,{once:true});
          let timer;const activity=()=>{clearTimeout(timer);timer=setTimeout(cancel,22500);};activity();
          try{
            const r=await fetch(endpoint,{credentials:"omit",referrerPolicy:"no-referrer",signal:hop.signal});
            if(!r.ok)throw Error(String(r.status));
            const reader=r.body.getReader(),dst=new Uint8Array(e.bytes);let count=0,last=0;
            for(;;){
              const {done,value}=await reader.read();if(done)break;
              if(count+value.byteLength>e.bytes)throw Error("文件超过该版大小");
              dst.set(value,count);count+=value.byteLength;activity();
              if(token!==work)return;
              if(Date.now()-last>300){last=Date.now();status.textContent=`正在读取 ${e.day} 版：${(count/1048576).toFixed(1)} / ${(e.bytes/1048576).toFixed(1)} MiB`;}
            }
            if(count!==e.bytes)throw Error("文件未读完");
            buffer=dst.buffer;prepared=await unpack(e,buffer);break;
          }catch{}finally{clearTimeout(timer);controller.signal.removeEventListener("abort",cancel);hop.abort();}
        }
        if(!prepared)throw Error("两个公共来源都未能提供校验通过的快照。可重试，或选择上方所示版次的本地 rdat.json。");
      }
      if(token!==work)return;
      current=prepared;
      if(method && cache)await cache.put(url(e),new Response(buffer)).catch(()=>{});
      if(token===work)render(e,number,prepared);
    } catch(err){if(token===work){status.textContent=err.message||"读取失败，请重新查询。";if(method){pending=true;load.hidden=false;load.textContent="重新读取快照";}}}
  }
  form.addEventListener("submit",ev=>{ev.preventDefault();void query(null);});
  input.addEventListener("input",reset);date.addEventListener("input",reset);
  load.addEventListener("click",()=>{if(pending)void query("remote");});
  file.addEventListener("change",()=>{if(file.files[0])void query("file",file.files[0]);});
})();
