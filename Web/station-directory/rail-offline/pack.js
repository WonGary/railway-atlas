/* data: © OpenStreetMap contributors, ODbL 1.0. Same reader in the map and the standalone viewer. */
globalThis.RailOffline = (() => {
  "use strict";
  const base=new URL("./",document.currentScript.src), root=new URL("../../",base);
  const hosted=new URL("https://wongary.github.io/railway-atlas/");
  const native=base.protocol==="atlasrail:", android=base.hostname==="appassets.androidplatform.net";
  const promises=new Map(), paths=new Map(); let opening, installed, busy=false;
  globalThis.addEventListener("storage",e=>{if(e.key==="atlas-cnrail-installed"){installed=null;paths.clear()}});
  async function response(url,options) {
    const r=await fetch(url,options); if(!r.ok) throw Error(`读取失败：HTTP ${r.status}`);return r;
  }
  function local(file) {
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
    if(!installed||fresh)installed=await read("config","active")||{cells:{},regions:{}};
    return installed;
  }
  async function activate(cells,regions){
    const d=await db();
    return new Promise((ok,no)=>{const tx=d.transaction("config","readwrite"),store=tx.objectStore("config"),q=store.get("active");
      let next; q.onsuccess=()=>{const prior=q.result||{cells:{},regions:{}};next={cells:{...prior.cells,...cells},regions:{...prior.regions,...regions}};store.put(next,"active");};
      tx.oncomplete=()=>{installed=next;paths.clear();ok(next)};tx.onabort=tx.onerror=()=>no(tx.error||Error("安装记录保存失败"));});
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
      const work=Object.entries(m.cells).filter(([,e])=>scope==="all"||e.region===scope),total=work.reduce((n,[,e])=>n+e.bytes,0);
      let done=0;const activated={},labels={},it=work.values();let failed=false;
      async function worker(){for(const [key,e] of it){
        if(failed)break;
        try{
          if(!/^data\/rail\/(?:detail|offline-detail)\/[\d-]+[a-f\d]*\.json$/.test(e.path)||!/^[a-f0-9]{64}$/.test(e.sha256))throw Error("下载清单无效");
          let bytes=await read("objects",e.sha256);
          const cached=bytes&&bytes.byteLength===e.bytes&&await digest(bytes)===e.sha256;
          if(!cached){
            bytes=await (await response(new URL(e.path,android?hosted:root),{cache:"no-store"})).arrayBuffer();
            if(bytes.byteLength!==e.bytes||await digest(bytes)!==e.sha256)throw Error("校验失败，原有地图仍可使用");
          }
          if(!usablePayload(bytes))throw Error("轨道分片格式无效，原有地图仍可使用");
          if(!cached)await save("objects",e.sha256,bytes);
          activated[key]=e.sha256;labels[e.region]=m.version;done+=e.bytes;progress(done,total);
        }catch(e){failed=true;throw e;}
      }}
      const outcomes=await Promise.allSettled([worker(),worker(),worker()]);const error=outcomes.find(x=>x.status==="rejected");if(error)throw error.reason;
      await activate(activated,labels);try{localStorage.setItem("atlas-cnrail-installed",String(Date.now()))}catch{}return work.length;
    }finally{busy=false}
  }
  async function cell(key){
    const a=await active(),sha=a.cells[key];if(!sha)return null;
    if(!paths.has(sha)){
      if(paths.size>10)paths.delete(paths.keys().next().value);
      paths.set(sha,(async()=>{if(native)return (await response(new URL(`objects/${sha}.json`,base))).json();
        const b=await read("objects",sha);if(!b)return null;return JSON.parse(new TextDecoder().decode(b));})().catch(e=>{paths.delete(sha);throw e}));
    }return paths.get(sha);
  }
  return {base,local,catalog,line,resolve,decode,install,active,cell};
})();
