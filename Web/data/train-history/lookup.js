"use strict";
const el=id=>document.getElementById(id), memo=new Map();
async function read(path){
  if(!memo.has(path))memo.set(path,fetch(path).then(r=>{if(!r.ok)throw Error(`无法读入 ${path}（${r.status}）`);return r.json()}).catch(e=>{memo.delete(path);throw e}));
  return memo.get(path);
}
function node(tag,text){const n=document.createElement(tag);if(text!=null)n.textContent=text;return n}
function link(text,url){const a=node("a",text);a.href=url;a.rel="noopener noreferrer";a.referrerPolicy="no-referrer";return a}
function clock(m){return m==null?"—":`${m>=1440?`+${Math.floor(m/1440)}日 `:""}${String(Math.floor(m%1440/60)).padStart(2,"0")}:${String(m%60).padStart(2,"0")}`}
function bucket(train){return String(Array.from(train,c=>c.charCodeAt(0)).reduce((a,b)=>a+b,0)%32).padStart(2,"0")}
let generation=0;
async function search(){
  const token=++generation, train=el("train").value.trim().toUpperCase(), day=el("day").value, div=el("results"), state=el("state");
  div.replaceChildren();state.textContent="";
  if(!/^[A-Z]{0,3}[0-9]{1,6}[A-Z]?$/.test(train)||!/^\d{4}-\d\d-\d\d$/.test(day)||day<"2010-01-01"){state.textContent="请填写完整车次和 2010 年起的始发日期。";return}
  state.textContent="正在查本地档案…";
  try{
    const [editions,data,cals]=await Promise.all([read("editions.json"),read(`by-code/${bucket(train)}.json`),read("calendars.json")]);
    if(token!==generation)return;
    const byId=new Map(editions.map(e=>[e.id,e])), rows=data[train]||[];
    const found=rows.filter(([id,,asof,cal])=>cal?(cals[id+":"+cal]||[]).includes(day):(asof||byId.get(id).day)===day);
    const other=rows.filter(([id,,asof,cal])=>!cal&&(asof||byId.get(id).day).startsWith(day.slice(0,4))&&(asof||byId.get(id).day)!==day);
    state.textContent=found.length?`找到 ${found.length} 份对应记录。`:"离线库没有这一天的该车次记录。";
    function card([id,variant,asof,cal,stops],exact){
      const e=byId.get(id),n=node("article"),book=e.mode==="dated-workbook",mode=cal?(book?"原表列日排图":"GTFS 排图"):(book?"动车组快照":"文献时刻");
      n.append(node("h2",`${train}　${stops[0][0]} → ${stops.at(-1)[0]}`));
      n.append(node("p",(cal?`${mode} · 始发日 ${day} · ${stops.length} 个站次`:`${mode} · ${book?"采集日":asof?"原表标注":"文献修订"} ${asof||e.day} · ${exact?"仅供对照，未证实开行":"不是所选日期的记录"}`)));
      if(book&&!cal)n.append(node("p","原表标为 ALL，未给出有效期。只按采集日展示。"));
      const d=node("details");d.open=exact;d.append(node("summary",`停站与到发时刻（${stops.length}）`));
      const t=node("table"),tr=node("tr");for(const x of ["序","车站","到","发"])tr.append(node("th",x));t.append(tr);
      stops.forEach(([s,a,b],i)=>{const r=node("tr");for(const v of [i+1,s,clock(a),clock(b)])r.append(node("td",v));t.append(r)});
      d.append(t);n.append(d,link(`${e.provider} · ${e.day} · ${e.rights}`,e.url));return n
    }
    for(const r of found)div.append(card(r,true));
    if(other.length){const d=node("details");d.append(node("summary",`同年其他文献（${other.length}），不可代替所选日`));for(const r of other)d.append(card(r,false));div.append(d)}
    const all=editions.filter(e=>e.provider==="RailLog"), prev=all.filter(e=>e.day<=day).at(-1),next=all.find(e=>e.day>day);
    if(prev||next){
      const s=node("section");s.append(node("h2","另查上游版次"),node("p","点链接才访问 RailLog，仅传车次与版号。这些表未镜像；相邻版次也不保证本车当日开行。"));
      for(const e of [prev,next].filter(Boolean)){const p=node("p"),u=new URL("https://api.raillog.top/api/train-timetables");u.search=new URLSearchParams({trainNumber:train,version:e.day.replaceAll("-",".")});p.append(link(`${e.day} 版 · 查 ${train}`,u));s.append(p)}div.append(s)
    }
    history.replaceState(null,"","?"+new URLSearchParams({train,day}));
  }catch(e){if(token===generation)state.textContent=e.message}
}
el("lookup").addEventListener("submit",e=>{e.preventDefault();search()});
const params=new URLSearchParams(location.search);if(params.has("train"))el("train").value=params.get("train");if(params.has("day"))el("day").value=params.get("day");search();
