/* data: © OpenStreetMap contributors, ODbL 1.0. Same reader in the map and the standalone viewer. */
globalThis.RailOffline = (() => {
  "use strict";
  const base=new URL("./",document.currentScript.src), root=new URL("../../",base);
  const hosted=new URL("https://wongary.github.io/railway-atlas/");
  const native=base.protocol==="atlasrail:", android=base.hostname==="appassets.androidplatform.net";
  const promises=new Map(), paths=new Map(); let opening, installed, busy=false;
  globalThis.addEventListener("storage",e=>{if(e.key==="atlas-cnrail-installed"){installed=null;notify()}});
  async function response(url,options) {
    const r=await fetch(url,options); if(!r.ok) throw Error(`读取失败：HTTP ${r.status}`);return r;
  }
  function localFile(file) {
    if(!promises.has(file)) promises.set(file,response(new URL(file,base)).then(r=>r.json()).catch(e=>{promises.delete(file);throw e}));
    return promises.get(file);
  }
  function decode(s) {
    let x=0,y=0,i=0;const a=[];
    function d(){let n=0,b,k=0;do {if(i>=s.length||k>30)throw Error("轨迹数据无效");b=s.charCodeAt(i++)-63;
      if(b<0||b>63)throw Error("轨迹编码无效");n|=(b&31)<<k;k+=5;}while(b>=32);return (n>>>1)^-(n&1);}
    while(i<s.length){x+=d();y+=d();a.push([y/1e5,x/1e5]);}return a;
  }
  async function catalog(){return local("catalog.json")}
  async function resolve(name,near){
    const c=await catalog(),key=c.aliases[name]||name;
    const rs=c.lines.filter(r=>r[0]===key||r[1]===key);
    if(rs.length===1)return rs[0];
    if(near){const hits=rs.filter(r=>{const [s,w,n,e]=r[4];return near[0]>=s-.02&&near[0]<=n+.02&&near[1]>=w-.02&&near[1]<=e+.02;});if(hits.length===1)return hits[0]}
    return null;
  }
  async function line(id,near){
    const row=await resolve(id,near);if(!row)return null;
    const table=await local(`shape-${String(row[3]).padStart(2,"0")}.json`),record=table[row[0]];
    return record&&{row,...record,geometry:record.parts.map(decode)};
  }
  function db(){
    if(!opening)opening=new Promise((ok,no)=>{const q=indexedDB.open("railway-atlas-cnrail-v1",1);
      q.onupgradeneeded=()=>{q.result.createObjectStore("objects");q.result.createObjectStore("config");};
      q.onsuccess=()=>ok(q.result);q.onerror=()=>no(q.error);}).catch(e=>{opening=null;throw e;});return opening;
  }
  async function read(store,key){const d=await db();return new Promise((ok,no)=>{const q=d.transaction(store).objectStore(store).get(key);q.onsuccess=()=>ok(q.result);q.onerror=()=>no(q.error)})}
  async function save(store,key,value){const d=await db();return new Promise((ok,no)=>{const tx=d.transaction(store,"readwrite");tx.objectStore(store).put(value,key);tx.oncomplete=()=>ok();tx.onabort=tx.onerror=()=>no(tx.error||Error("存储失败"));})}
  async function active(fresh=false){
    if(native)return (await response(new URL("active.json",base),{cache:"no-store"})).json();
    if(!installed||fresh){
      installed=await read("config","active")||{cells:{},regions:{}};
      const selected=await (sessionBase??=openBase());
      if((installed.revision||0)<=(selected.manifest.revision||0))pageCells=installed.cells;
    }
    return installed;
  }
  const autoKey="railway-atlas-auto-rail-v1";
  const files=["catalog.json","pins.json","coarse.json",...Array.from({length:16},(_,i)=>"shape-"+String(i).padStart(2,"0")+".json")];
  const directory="station-directory/rail-offline/";
  let sessionBase, controller, pageCells;
  function onlineMode(){
    try {
      const mode=typeof AtlasPrefs!=="undefined" ? AtlasPrefs.value.mode :
        JSON.parse(localStorage.getItem("railway-atlas-map-settings-v1")||"{}").mode;
      return !mode || mode==="online";
    }catch{return false}
  }
  const bundled=()=>localFile("packs.json");
  function check(ok){if(!ok)throw Error("全国铁路清单不完整或不兼容")}
  function validate(m,prior){
    const valid=x=>x && Number.isSafeInteger(x.bytes) && x.bytes>0 && x.bytes<=16000000 && /^[a-f0-9]{64}$/.test(x.sha256);
    check(m?.schema===1 && m.zoom===7 && m.extent===262144 && /^cn1-[a-f0-9]{14}$/.test(m.version) &&
      Number.isSafeInteger(m.revision) && m.revision>=1 && m.regions && m.cells && m.baseFiles &&
      /^\d{4}-\d\d-\d\d$/.test(m.geometryDate));
    const cells=Object.entries(m.cells),regions=Object.keys(m.regions);
    check(cells.length>0 && cells.length<=2048 && regions.length>0 && regions.length<=64 &&
      regions.every(k=>/^[a-z][a-z0-9-]{0,30}$/.test(k) && typeof m.regions[k]==="string" && cells.some(([,v])=>v.region===k)));
    check(Object.keys(m.baseFiles).length===files.length && files.every(f=>valid(m.baseFiles[f])));
    for(const [key,v] of cells){
      const [x,y]=key.split("/").map(Number);
      check(valid(v) && Number.isInteger(x) && Number.isInteger(y) && x>=0 && x<128 && y>=0 && y<128 &&
        key===x+"/"+y && Object.hasOwn(m.regions,v.region) &&
        (v.path==="data/rail/detail/"+x+"-"+y+"-"+v.sha256.slice(0,12)+".json" ||
         v.path==="data/rail/offline-detail/"+x+"-"+y+"-"+v.sha256.slice(0,14)+".json"));
    }
    check([...Object.values(m.baseFiles),...Object.values(m.cells)].reduce((n,v)=>n+v.bytes,0)<=160000000);
    if(prior){
      if(m.revision<prior.revision || m.geometryDate<prior.geometryDate)throw Error("官网清单较旧，未降级");
      if(m.revision===prior.revision)check(m.version===prior.version &&
        Object.keys(prior.cells).length===cells.length && cells.every(([k,v])=>prior.cells[k]?.sha256===v.sha256 && prior.cells[k].region===v.region) &&
        files.every(f=>m.baseFiles[f].sha256===prior.baseFiles[f].sha256));
      check(Object.keys(prior.regions).every(k=>regions.includes(k)) && cells.length>=Object.keys(prior.cells).length*.9);
    }
    return m;
  }
  async function remote(path,max,signal){
    const abort=new AbortController(),cancel=()=>abort.abort();
    signal.throwIfAborted();signal.addEventListener("abort",cancel,{once:true});
    const timer=setTimeout(cancel,30000);
    try{
      const r=await response(new URL(path,hosted),{cache:"no-store",redirect:"error",credentials:"omit",referrerPolicy:"no-referrer",signal:abort.signal});
      if(Number(r.headers.get("content-length"))>max)throw Error("更新文件过大");
      const reader=r.body.getReader(),chunks=[];let size=0;
      for(;;){
        const {done,value}=await reader.read();if(done)break;
        size+=value.length;if(size>max){await reader.cancel();throw Error("更新文件超过清单大小")}
        chunks.push(value);
      }
      const bytes=new Uint8Array(size);let i=0;
      for(const c of chunks){bytes.set(c,i);i+=c.length}
      return bytes.buffer;
    }finally{clearTimeout(timer);signal.removeEventListener("abort",cancel)}
  }
  const parse=bytes=>JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  async function verified(bytes,item){return bytes?.byteLength===item.bytes && await digest(bytes)===item.sha256}
  function validateBase(m,data){
    const c=data["catalog.json"],names=new Map(),ids=new Set();
    check(c.version===m.version && c.buckets===16 && c.lines.length>0 && c.aliases &&
      Array.isArray(data["pins.json"]) && data["pins.json"].length>0 && Array.isArray(data["coarse.json"]));
    for(const [id,name,,i,box,count] of c.lines){
      const record=data[files[3+i]]?.[id];
      check(typeof id==="string" && !ids.has(id) && typeof name==="string" && Number.isInteger(i) && i>=0 && i<16 &&
        box.length===4 && box.every(Number.isFinite) && record?.parts?.length && record.stops.length===count &&
        Array.isArray(record.connections));
      ids.add(id);
      for(const part of record.parts)check(typeof part==="string" && decode(part).length>=2);
      for(const stop of [...record.stops,...record.connections])names.set(stop[0],stop[1]);
    }
    for(const [id,name,lat,lon,,refs] of data["pins.json"]){
      check(names.get(id)===name && Number.isFinite(lat) && Number.isFinite(lon) && Math.abs(lat)<=90 && Math.abs(lon)<=180 &&
        Array.isArray(refs) && refs.every(id=>ids.has(id)));
      names.delete(id);
    }
    check(!names.size && data["coarse.json"].length>0);
    for(const [id,parts] of data["coarse.json"])check(ids.has(id) && parts.every(p=>typeof p==="string" && decode(p).length>=2));
  }
  // A page pins a complete base generation. A new one is opened on reload.
  async function openBase(){
    const built=await bundled();
    if(native)return {manifest:built};
    try{
      const saved=await read("config","base");
      if(saved && saved.manifest.revision>built.revision){
        validate(saved.manifest,built);
        const data={};
        for(const f of files){
          check(await verified(saved.bytes[f],saved.manifest.baseFiles[f]));
          data[f]=parse(saved.bytes[f]);
        }
        validateBase(saved.manifest,data);
        return {manifest:saved.manifest,data};
      }
    }catch{/* Incomplete browser storage must not break the bundled map. */}
    return {manifest:built};
  }
  async function local(file){
    if(file!=="packs.json" && !files.includes(file))return localFile(file);
    const selected=await (sessionBase??=openBase());
    if(file==="packs.json")return selected.manifest;
    return selected.data?.[file] ?? localFile(file);
  }
  function notify(){
    paths.clear();
    globalThis.dispatchEvent(new Event("atlas-rail-updated"));
  }
  async function commit(prior,next,baseRecord){
    const d=await db();
    await new Promise((ok,no)=>{
      const tx=d.transaction("config","readwrite"),store=tx.objectStore("config"),q=store.get("active");
      q.onsuccess=()=>{
        if((q.result?.serial||0)!==(prior.serial||0)){tx.abort();return}
        next.serial=(prior.serial||0)+1;
        if(baseRecord)store.put(baseRecord,"base");
        store.put(next,"active");
      };
      tx.oncomplete=ok;tx.onabort=tx.onerror=()=>no(tx.error||Error("另一页面已更新，请重试"));
    });
    if(baseRecord)pageCells=prior.cells;
    installed=next;notify();
    try{localStorage.setItem("atlas-cnrail-installed",String(Date.now()))}catch{}
  }
  async function sync(apply=false,progress=()=>{},automatic=false){
    if(busy)throw Error("有下载正在进行");
    if(native)throw Error("请在应用的数据面板更新");
    busy=true;controller=new AbortController();
    const signal=controller.signal;
    try{
      const prior=await active(true),current=await local("packs.json"),built=await bundled();
      if((prior.revision||0)>current.revision && (await openBase()).manifest.revision>current.revision)
        throw Error("已有新版目录，请重新打开地图");
      const raw=parse(await remote(directory+"packs.json",512000,signal));
      // Older deployments can serve the identical pre-revision bundle.
      const legacy=raw.revision==null;
      if(legacy)check(raw.schema===1 && raw.zoom===7 && raw.extent===262144 && raw.cells &&
        Object.keys(raw.cells).length===Object.keys(current.cells).length &&
        Object.entries(current.cells).every(([k,v])=>raw.cells[k]?.sha256===v.sha256 && raw.cells[k].region===v.region));
      const m=legacy?validate(current,current):validate(raw,current);
      if(m.revision<(prior.revision||0))throw Error("官网版本低于已保存版本，未降级");
      const regions=new Set(Object.keys(prior.regions));
      for(const key of Object.keys(prior.cells))if(current.cells[key])regions.add(current.cells[key].region);
      const all=prior.all ?? (Object.keys(current.cells).length>0 && Object.keys(current.cells).every(k=>prior.cells[k]));
      check([...regions].every(k=>Object.hasOwn(m.regions,k)));
      const work=Object.entries(m.cells).filter(([,v])=>all||regions.has(v.region));
      check(!Object.keys(prior.cells).length || work.length>=Object.keys(prior.cells).length*.9);
      const missing=[],cells={},labels={};
      for(const [k,item] of work){
        signal.throwIfAborted();
        cells[k]=item.sha256;labels[item.region]=m.version;
        if(!await verified(await read("objects",item.sha256),item))missing.push(item);
      }
      const baseChanged=m.revision>current.revision;
      const baseDelta=files.filter(f=>m.baseFiles[f].sha256!==current.baseFiles[f].sha256);
      const total=[...missing,...baseDelta.map(f=>m.baseFiles[f])].reduce((n,e)=>n+e.bytes,0);
      const change=baseChanged || missing.length || work.some(([k,e])=>prior.cells[k]!==e.sha256) ||
        Object.keys(prior.cells).length!==work.length;
      const summary={legacy,changed:Boolean(change),grids:missing.length,files:baseDelta.length,bytes:total,date:m.geometryDate,reopen:baseChanged,version:m.version};
      if(!apply || !change)return summary;
      let record,done=0;
      const verifyAuto=()=>{signal.throwIfAborted();if(automatic && (!onlineMode() || localStorage.getItem(autoKey)!=="1"))throw Error("自动更新已暂停")};
      if(baseChanged){
        const bytes={},data={},saved=await read("config","base");
        for(const f of files){
          verifyAuto();
          const target=m.baseFiles[f];
          let buf=saved?.bytes?.[f];
          if(!await verified(buf,target) && built.baseFiles[f].sha256===target.sha256)
            buf=await (await response(new URL(f,base))).arrayBuffer();
          if(!await verified(buf,target)){
            buf=await remote(directory+f,target.bytes,signal);
            check(await verified(buf,target));done+=target.bytes;progress(done,total);
          }
          bytes[f]=buf;data[f]=parse(buf);
        }
        validateBase(m,data);record={manifest:m,bytes};
      }
      for(const item of missing){
        verifyAuto();
        const bytes=await remote(item.path,item.bytes,signal);
        if(!await verified(bytes,item)||!usablePayload(bytes))throw Error("细轨分片校验失败");
        await save("objects",item.sha256,bytes);done+=item.bytes;progress(done,total);
      }
      verifyAuto();
      await commit(prior,{cells,regions:labels,all,revision:m.revision},record);
      return summary;
    }finally{controller=null;busy=false}
  }
  async function digest(bytes){return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",bytes)),x=>x.toString(16).padStart(2,"0")).join("")}
  function usablePayload(bytes){
    function shape(s){
      if(typeof s!=="string")return false;
      let values=0,cont=0;
      for(let i=0;i<s.length;i++){
        const v=s.charCodeAt(i)-63;
        if(v<0||v>63||cont>6)return false;
        if(v>=32)cont++;else{cont=0;values++}
      }
      return cont===0&&values>=4&&values%2===0;
    }
    try{
      const rows=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
      return Array.isArray(rows)&&rows.length>0&&rows.every(r=>Array.isArray(r)&&r.length===10
        &&Number.isSafeInteger(r[0])&&r[0]>0&&r.slice(1,5).every(s=>typeof s==="string")
        &&r.slice(5,9).every(Number.isSafeInteger)&&r[5]<=r[7]&&r[6]<=r[8]&&shape(r[9]));
    }catch{return false}
  }
  async function install(scope,progress=()=>{}){
    if(busy)throw Error("有下载正在进行");busy=true;
    try{
      const m=await local("packs.json"); if(scope!=="all"&&!Object.hasOwn(m.regions,scope))throw Error("未知地区");
      if(native){const result=await window.webkit.messageHandlers.railInstall.postMessage({scope});
        paths.clear();return result;}
      const prior=await active(true);
      if((prior.revision||0)>(m.revision||0))throw Error("请重开地图后下载新版细轨");
      const work=Object.entries(m.cells).filter(([,e])=>scope==="all"||e.region===scope),total=work.reduce((n,[,e])=>n+e.bytes,0);
      let done=0;const activated={},labels={},it=work.values();let failed=false;
      async function worker(){for(const [key,e] of it){
        if(failed)break;
        try{
          if(!/^data\/rail\/(?:detail|offline-detail)\/[\d-]+[a-f\d]*\.json$/.test(e.path)||!/^[a-f0-9]{64}$/.test(e.sha256))throw Error("下载清单无效");
          let bytes=await read("objects",e.sha256);
          const cached=bytes&&bytes.byteLength===e.bytes&&await digest(bytes)===e.sha256;
          if(!cached){
            bytes=await (await response(new URL(e.path,android || m.revision>(await bundled()).revision?hosted:root),{cache:"no-store"})).arrayBuffer();
            if(bytes.byteLength!==e.bytes||await digest(bytes)!==e.sha256)throw Error("校验失败，原有地图仍可使用");
          }
          if(!usablePayload(bytes))throw Error("轨道分片格式无效，原有地图仍可使用");
          if(!cached)await save("objects",e.sha256,bytes);
          activated[key]=e.sha256;labels[e.region]=m.version;done+=e.bytes;progress(done,total);
        }catch(e){failed=true;throw e;}
      }}
      const outcomes=await Promise.allSettled([worker(),worker(),worker()]);const error=outcomes.find(x=>x.status==="rejected");if(error)throw error.reason;
      await commit(prior,{cells:{...prior.cells,...activated},regions:{...prior.regions,...labels},
        revision:m.revision||0,all:scope==="all"||prior.all===true});return work.length;
    }finally{busy=false}
  }
  async function cell(key){
    const a=await active(),m=await local("packs.json");
    // A tab displaying the old catalog must not pair it with a later set of tracks.
    const sha=(a.revision||0)>m.revision ? pageCells?.[key] : a.cells[key];
    if(!sha)return null;
    if(!paths.has(sha)){
      if(paths.size>10)paths.delete(paths.keys().next().value);
      paths.set(sha,(async()=>{if(native)return (await response(new URL(`objects/${sha}.json`,base))).json();
        const b=await read("objects",sha);if(!b)return null;return JSON.parse(new TextDecoder().decode(b));})().catch(e=>{paths.delete(sha);throw e}));
    }return paths.get(sha);
  }
  function bindSync(){
    const $=id=>document.getElementById(id);
    if(!$("railSyncCheck")||native)return;
    const note=$("railSyncNote"),toggle=$("railSyncAuto"),lastKey=autoKey+"-last";
    const buttons=[$("railSyncCheck"),$("railSyncApply")];
    const mb=n=>(n/1e6).toFixed(2)+" MB";
    let running=false,autoRun=false;
    const get=key=>{try{return localStorage.getItem(key)}catch{return null}};
    function last(){
      const t=Number(get(lastKey));
      return t?" · 上次同步 "+new Date(t).toLocaleString("zh-CN",{month:"numeric",day:"numeric",hour:"2-digit",minute:"2-digit"}):"";
    }
    async function describe(){
      try{
        const [a,m]=await Promise.all([active(true),local("packs.json")]);
        if(!running)$("railSyncSummary").textContent="轨道 "+m.geometryDate+" · 已保存 "+Object.keys(a.cells).length+"/"+Object.keys(m.cells).length+" 格"+last();
        $("railSyncReload").hidden=!(a.revision>m.revision);
      }catch{note.textContent="本机离线存储不可用"}
    }
    async function run(apply,automatic=false){
      if(running||busy)return;
      running=true;autoRun=automatic;
      for(const el of buttons)el.disabled=true;
      if($("go"))$("go").disabled=true;
      $("railSyncCancel").hidden=false;
      note.textContent="正在对照官网清单和已保存的网格…";
      try{
        const r=await sync(apply,(n,t)=>note.textContent="已校验 "+mb(n)+" / "+mb(t),automatic);
        const delta=r.files+" 个目录文件、"+r.grids+" 个网格 · "+mb(r.bytes);
        if(apply || !r.changed)try{localStorage.setItem(lastKey,String(Date.now()))}catch{}
        note.textContent=!r.changed?(r.legacy?"细轨与官网一致，使用本机新版目录。":"已是官网版本，无需下载"):(apply?"已同步 ":"可更新 ")+delta+(r.reopen&&apply?"。重新打开后使用新版目录。":"");
      }catch(e){note.textContent=(e.name==="AbortError"?"已取消或连接超时":e.message)+"。保留原有地图。"}
      finally{
        running=false;autoRun=false;
        for(const el of buttons)el.disabled=false;
        if($("go"))$("go").disabled=false;
        $("railSyncCancel").hidden=true;
        await describe();
      }
    }
    function due(){
      toggle.checked=get(autoKey)==="1";
      if(!toggle.checked || !onlineMode() || !navigator.onLine){
        if(autoRun)controller?.abort();
        return;
      }
      if(!document.hidden && Date.now()-Number(get(lastKey))>=86400000 && Date.now()-Number(get(autoKey+"-attempt"))>=3600000){
        try{localStorage.setItem(autoKey+"-attempt",String(Date.now()))}catch{return}
        void run(true,true);
      }
    }
    buttons[0].onclick=()=>run(false);buttons[1].onclick=()=>run(true);
    $("railSyncReload").onclick=()=>location.reload();
    $("railSyncCancel").onclick=()=>controller?.abort();
    toggle.onchange=()=>{
      try{localStorage.setItem(autoKey,toggle.checked?"1":"0");localStorage.removeItem(autoKey+"-attempt")}
      catch{toggle.checked=false;note.textContent="无法保存自动更新选项";return}
      if(toggle.checked && !onlineMode())note.textContent="切换到在线浏览后自动同步";
      due();
    };
    globalThis.addEventListener("atlas-rail-updated",describe);
    globalThis.addEventListener("storage",e=>{if([autoKey,"railway-atlas-map-settings-v1"].includes(e.key))due()});
    for(const e of ["online","offline","atlas-network-mode"])globalThis.addEventListener(e,due);
    document.addEventListener("visibilitychange",due);
    setInterval(due,3600000);void describe();due();
  }
  return {base,local,catalog,line,resolve,decode,install,active,cell,bindSync,sync,onlineMode,autoKey,cancel:()=>controller?.abort()};
})();
