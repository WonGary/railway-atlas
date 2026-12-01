(() => {
  'use strict';
  if (location.origin !== 'https://cx.12306.cn' || location.pathname !== '/tlcx/jfinformation.html') return;
  const id = 'railway-passport-points-panel';
  if (document.getElementById(id)) return;
  const L = globalThis.RailwayPassportPoints;
  const host = document.createElement('div');
  host.id = id;
  host.style.cssText = 'position:fixed;z-index:2147483000;top:8px;right:8px;width:min(410px,96vw)';
  const root = host.attachShadow({mode:'closed'});
  const node = (parent,tag,text='') => { const e=document.createElement(tag); e.textContent=text; parent.append(e); return e; };
  node(root,'style',`:host{all:initial}section{color-scheme:light dark;background:Canvas;color:CanvasText;border:1px solid GrayText;
    padding:12px;border-radius:8px;box-shadow:0 2px 10px #0003;max-height:85vh;overflow:auto;font:14px/1.5 system-ui,sans-serif}
    h2,p{margin:2px 0 7px}h2{font-size:16px}button,input,select{font:inherit}button,select,input{max-width:100%}
    button,label{margin:3px 6px 3px 0}label{display:inline-flex;align-items:center;gap:4px}input[type=text]{width:8em}
    .rows{max-height:32vh;overflow:auto}.row{padding:6px 0;border-top:1px solid GrayText}small{display:block}
    [role=status]{white-space:pre-line}summary{cursor:pointer}button:focus-visible,input:focus-visible,select:focus-visible{outline:2px solid Highlight}`);
  const box=node(root,'section'); box.setAttribute('aria-label','铁路护照积分助手');
  node(box,'h2',`铁路护照 · 积分助手 ${chrome.runtime.getManifest().version}`);
  node(box,'p','座位号和铺位不能自动填写。可对照手机 12306 手填，也可以留空。');
  node(box,'small','在官网亲自查询、展开明细和翻页。本工具不代点官网按钮。');
  const label=(parent,text,el)=>{const wrap=node(parent,'label');el.setAttribute('aria-label',text);
    wrap.append(el);node(wrap,'span',text);return el;};
  const field=(p,title,initial='',placeholder='')=>{const e=document.createElement('input');e.type='text';e.value=initial;
    e.placeholder=placeholder;e.autocomplete='off';e.spellcheck=false;return label(p,title,e);};
  const check=(p,title)=>{const e=document.createElement('input');e.type='checkbox';return label(p,title,e);};
  const button=(p,title,fn)=>{const e=node(p,'button',title);e.type='button';e.addEventListener('click',fn);return e;};
  const pick=(p,title,values,initial,fn)=>{const e=document.createElement('select');
    for(const v of values){const o=node(e,'option',v||'按原提示');o.value=v;}e.value=initial;
    e.addEventListener('change',()=>fn(e.value));return label(p,title,e);};
  const self=field(box,'本人姓名','','仅在此页比对'); self.maxLength=100;
  const listen=check(box,'随我展开时收录');const double=check(box,'我的乘车积分按双倍规则估价');
  const status=node(box,'p');status.setAttribute('role','status');
  const totals=node(box,'small');
  const entries=[], seen=new Set(), names=new WeakMap(), selected=new Set();
  let observer, timer, rev=0, saved=0;
  const q=s=>document.querySelector(s);
  const visible=e=>!!e?.getClientRects().length && getComputedStyle(e).visibility!=='hidden';
  const table=()=>q('.tab-item table.table-border-bottom') || q('table.table-border-bottom');
  const fullRow=r=>r?.matches('tr.table-bar.active') && visible(r) && r.nextElementSibling?.matches('tr.table-in-wrap') && visible(r.nextElementSibling);
  const siteQuery=()=>JSON.stringify([q('#dataStart')?.value,q('#dataEnd')?.value,q('#jfAllCont li.active')?.textContent.trim()]);
  const lines=()=>Array.from(table()?.querySelectorAll('tr.table-bar')||[]);
  const clean=s=>/^(?:undefined|null|未知|--|暂无)$/iu.test(s||'')?'':(s||'').trim();
  function read(row) {
    if (!fullRow(row)) return 0;
    const rows=lines(),pos=rows.indexOf(row)+1;
    const total=q('#totalAll')?.textContent.match(/共\s*(\d+)\s*条/u);
    const page=q('#page-right .laypage_curr')?.textContent.trim() ||
      (total && Number(total[1])===rows.length?'1':'');
    if (!pos || !/^[1-9]\d*$/u.test(page)) return 0;
    const type=clean(row.cells[2]?.textContent),rawPoints=clean(row.cells[1]?.textContent);
    const key=JSON.stringify([siteQuery(),page,pos,type,rawPoints]);
    if (seen.has(key)) return 0;
    const parts=[];let partCount=0,adjustment=L.adjustments.test(type)||L.adjustments.test(row.cells[4]?.textContent||'');
    for(let detail=row.nextElementSibling;detail?.matches('tr.table-in-wrap');detail=detail.nextElementSibling) {
      if(!visible(detail)) continue;
      for(const tr of detail.querySelectorAll('table.table-in tr')) {
        const fields=Array.from(tr.cells,cell=>cell.textContent.replace(/\s+/gu,' ').trim());
        const field=name=>clean(fields.find(s=>s.startsWith(name+'：')||s.startsWith(name+':'))?.slice(name.length+1));
        const route=fields.map(s=>s.match(/^([^:：]+?)\s*(?:--|→|—)\s*([^:：]+?)$/u)).find(Boolean);
        if(!route && !fields.some(s=>/^(?:乘车日期|车次|乘车人|席别|车厢号|订单号)\s*[:：]/u.test(s))) continue;
        partCount++; adjustment ||= fields.some(s=>L.adjustments.test(s));
        const day=field('乘车日期'),train=field('车次'),from=clean(route?.[1]),to=clean(route?.[2]);
        if(!/^\d{4}-\d\d-\d\d$/u.test(day)||!/^[A-Z]?\d{1,5}(?:\/\d{1,5})?$/iu.test(train)||!from||!to||from===to) continue;
        const attr=L.category(['票种','票种名称','票价类型','车票属性','车票类型','旅客类型'].map(field).find(Boolean))||'待定';
        parts.push({day,train,from,to,kind:field('席别'),coach:field('车厢号'),attr,passenger:field('乘车人')});
      }
    }
    if(!parts.length) return 0;
    const review=[type!=='乘车积分'||adjustment?'该流水需核对':'',partCount>1?'同一流水有多条详情':'',
      partCount>parts.length?'部分详情未识别':''].filter(Boolean).join('；');
    parts.forEach(({passenger,...p},partIndex)=>{const r={...p,page,pos,type,rawPoints,partIndex,partCount,adjustment,review,
      ownerMatch:L.matchOwner(passenger,self.value)};names.set(r,passenger);entries.push(r);});
    seen.add(key);rev++;return parts.length;
  }
  function stopWatching(){observer?.disconnect();clearTimeout(timer);}
  // Observe only the result row the user clicked and only until its visible detail arrives.
  function onExpand(e){if(!listen.checked||!e.isTrusted) return;
    const row=e.target.closest?.('tr.table-bar');if(!row||!table()?.contains(row))return;
    stopWatching();const query=siteQuery();
    const collect=()=>{if(!row.isConnected||query!==siteQuery()||!listen.checked){stopWatching();return;}
      if(!fullRow(row))return;const n=read(row);if(n){stopWatching();refresh(`收录了 ${n} 条明细。`);}};
    observer=new MutationObserver(collect);observer.observe(row.parentNode,{childList:true,subtree:true,attributes:true});
    timer=setTimeout(stopWatching,15000);queueMicrotask(collect);
  }
  listen.addEventListener('change',()=>{if(!listen.checked) stopWatching();});
  document.addEventListener('click',onExpand,true);
  button(box,'收录当前已展开明细',()=>{const n=lines().reduce((a,r)=>a+read(r),0);
    refresh(n?`收录了 ${n} 条明细。`:'没有新增：请手动展开一笔，等详情显示。收过的同页流水不会重复。');});
  const edit=node(box,'details');node(edit,'summary','核对车票、座位和票价');
  const filters={'全部':()=>true,'票种待定':r=>r.type==='乘车积分'&&r.partCount===1&&!r.adjustment&&(r.attr||'待定')==='待定',
    '本人':r=>L.owner(r)==='本人','归属待核对':r=>L.owner(r)==='待核对','待核对':L.pending};
  const filter=pick(edit,'显示',Object.keys(filters),'全部',()=>{selected.clear();refresh();});
  const shown=()=>entries.filter(filters[filter.value]);
  button(edit,'全选当前列表',()=>{for(const r of shown())selected.add(r);refresh();});
  button(edit,'清空选择',()=>{selected.clear();refresh();});
  for(const [prop,value] of [['attr','学生票'],['attr','全价票'],['decision','保留'],['decision','排除'],['decision','待核对']]){
    button(edit,'标为'+value,()=>{if(!selected.size)return;for(const r of selected)r[prop]=value;
      rev++;selected.clear();refresh();});
  }
  const list=node(edit,'div');list.className='rows';
  function refresh(msg){if(msg)status.textContent=msg;
    totals.textContent=`已收录 ${entries.length} 条；可导入本人护照 ${entries.filter(L.candidate).length} 条。刷新或关闭前请导出全部。`;
    if(!edit.open)return;
    list.replaceChildren();const showing=shown();for(const r of selected)if(!showing.includes(r))selected.delete(r);
    for(const r of showing){const card=node(list,'div');card.className='row';const sel=check(card,`${r.day} ${r.train}　${r.from} → ${r.to}`);
      sel.checked=selected.has(r);sel.onchange=()=>{if(sel.checked)selected.add(r);else selected.delete(r);};
      node(card,'small',`${r.type} · ${r.kind} · ${r.coach?r.coach+' 车 · ':''}乘车人：${names.get(r)||'未显示'} · ${L.owner(r)}`);
      pick(card,'归属',['','本人','非本人','待核对'],r.ownerMark||'',v=>{r.ownerMark=v;r.oldOwnerMark=false;rev++;refresh();});
      pick(card,'票种',L.categories,r.attr||'待定',v=>{r.attr=v;rev++;refresh();});
      pick(card,'核对决定',L.decisions,r.decision||'',v=>{r.decision=v;rev++;refresh();});
      const seat=field(card,'座位号（手填）',r.seat||'','17B、17a、3下铺');seat.autocapitalize='off';
      seat.oninput=()=>{r.seat=seat.value.trim();rev++;};
      if(L.manualAllowed(r)){const f=field(card,'手填票价',r.manual||'','整元或半元');f.onchange=()=>{
        const v=L.manual(f.value);if(v===null){f.value=r.manual||'';status.textContent='手填票价只接受整元或半元。';return;}
        r.manual=v;rev++;refresh();};}
      const memo=field(card,'备注',r.note||'');memo.oninput=()=>{r.note=memo.value.trim();rev++;};
      const f=L.fare(r,double.checked);node(card,'small',f.amount?`${f.amount} 元 · ${f.why}`:f.why);
    }
  }
  self.onchange=()=>{for(const r of entries)r.ownerMatch=L.matchOwner(names.get(r),self.value);rev++;refresh();};
  double.onchange=()=>{rev++;refresh();};edit.ontoggle=()=>refresh();
  function save(mode){const data=mode==='全部'? entries:mode==='待核对'?entries.filter(L.pending):entries.filter(L.candidate);
    if(!data.length){refresh('没有符合条件的记录。请先收录明细、核对乘车人；本人兑换票确认乘过后标为「保留」。');return;}
    const csv=mode==='护照导入'?L.passportCSV(data,double.checked):L.csv(data,double.checked);
    const url=URL.createObjectURL(new Blob(['\uFEFF',csv],{type:'text/csv;charset=utf-8'}));
    const a=node(box,'a');a.download=`12306积分-${mode}-${new Date().toISOString().replace(/[-:.]/gu,'')}.csv`;
    a.href=url;a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
    if(mode==='全部')saved=rev;refresh(`已导出 ${data.length} 条。请在浏览器下载列表确认。`);}
  button(box,'导出护照导入文件',()=>save('护照导入'));
  button(box,'导出全部',()=>save('全部'));button(box,'导出待核对',()=>save('待核对'));
  const old=node(box,'input');old.type='file';old.accept='.csv,text/csv';old.hidden=true;
  button(box,'带回旧表填写内容',()=>old.click());old.onchange=async()=>{const f=old.files?.[0];old.value='';if(!f)return;
    if(f.size>5_000_000){refresh('请选择小于 5 MB 的积分明细 CSV。');return;}
    try{const m=L.merge(entries,await f.text());if(m.fields)rev++;refresh(`已带回 ${m.rows} 条记录的填写内容。`+
      (m.issues.length?`\n${m.issues.length} 项未合并：\n${m.issues.slice(0,12).join('\n')}`:''));}catch(e){refresh(e.message);}};
  button(box,'关闭',()=>{if(saved!==rev&&!window.confirm('还有未导出为「全部」的更改，关闭会清空。继续？'))return;
    stopWatching();document.removeEventListener('click',onExpand,true);host.remove();});
  document.body.append(host);refresh('手动展开积分明细后点「收录当前已展开明细」，或勾选「随我展开时收录」。');
})();
