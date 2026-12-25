// One shared request per line. A failed or partial transfer must be retriable.
// No code from a station board or a dated supplement is evaluated.
globalThis.CorridorLoader=(()=>{
  "use strict";
  const folder="./station-directory/major/corridors/";
  const cacheKey="railway-atlas-corridor-days-v1";
  const unavailable="暂时无法核对该日计划，仍可使用已保存的日期。";
  function check(ok,msg){if(!ok)throw Error(msg)}
  async function read(url,max,options={},stopAfter=12500){
    const controller=new AbortController(),cancel=()=>controller.abort();
    const timeout=setTimeout(cancel,stopAfter);
    options.signal?.addEventListener("abort",cancel,{once:true});
    try{
      if(options.signal?.aborted)cancel();
      const offline=typeof AtlasPrefs!=="undefined"&&AtlasPrefs.value.mode!=="online";
      const local=nativeBridge()||location.hostname==="127.0.0.1"||location.hostname==="localhost";
      if(offline&&options.cache==="no-store")throw Error("当前只用本机资料。");
      const r=offline&&!local ? await globalThis.caches?.match(new URL(url,document.baseURI).href) :
        await fetch(url,{credentials:"omit",redirect:"error",...options,signal:controller.signal});
      check(r,"本机没有保存这份资料，请在在线模式下加载一次。");
      if(!r.ok){
        const error=Error(r.status===403||r.status===429?"站牌暂不接受查询，请稍后再试。":unavailable);
        error.status=r.status;throw error;
      }
      check(Number(r.headers.get("content-length")||0)<=max,"资料超出预期大小");
      if(!r.body?.getReader){
        const data=await r.arrayBuffer();check(data.byteLength<=max,"资料超限");return data;
      }
      const reader=r.body.getReader(),chunks=[];let size=0;
      for(;;){
        const {value,done}=await reader.read();if(done)break;
        size+=value.length;
        if(size>max){await reader.cancel();throw Error("资料超限")}
        chunks.push(value);
      }
      const out=new Uint8Array(size);let p=0;
      for(const c of chunks){out.set(c,p);p+=c.length}
      return out.buffer;
    }finally{
      clearTimeout(timeout);options.signal?.removeEventListener("abort",cancel);
    }
  }
  const decode=buf=>new TextDecoder("utf-8",{fatal:true}).decode(buf);
  const readJSON=async(name,options,max=256000)=>JSON.parse(decode(await read(folder+name,max,options)));
  function nativeBridge(){
    return location.origin==="https://appassets.androidplatform.net"||location.origin==="http://127.0.0.1:18763";
  }
  async function open(){
    const seed=await readJSON("catalog.json",{priority:"high",cache:"no-cache"});
    let base=seed,saved=[],extended=false,direct=nativeBridge();
    try{base=CorridorDates.bundled(seed);extended=!!seed.supplement}catch{}
    try{
      const raw=localStorage.getItem(cacheKey);
      if(raw&&raw.length<256000)saved=CorridorDates.usable(base,JSON.parse(raw));
    }catch{}
    let data=CorridorDates.merge(base,saved),api=RailCorridors.create(data);
    const paths=new Map();
    function geometry(line){
      if(!Object.hasOwn(seed.trackFiles,line))throw Error("未找到这条线路的轨道");
      if(!paths.has(line))paths.set(line,(async()=>{
        const spec=seed.trackFiles[line],file="tracks/"+line+"-"+spec.sha256.slice(0,16)+".json";
        const raw=await read(folder+file,spec.bytes,{priority:"high"});
        check(globalThis.crypto?.subtle,"校验参考轨道需要 HTTPS 或本机地址");
        const digest=new Uint8Array(await crypto.subtle.digest("SHA-256",raw));
        check(raw.byteLength===spec.bytes&&Array.from(digest,n=>n.toString(16).padStart(2,"0")).join("")===spec.sha256,
          "轨道与站牌版本不同，请联网重试");
        const route=JSON.parse(decode(raw));
        check(Object.keys(route).length===1&&route[line],"未找到这条线路的轨道");
        return route;
      })().catch(e=>{paths.delete(line);throw e}));
      return paths.get(line);
    }
    function keep(r){
      const next=CorridorDates.upsert(base,saved,r,direct),candidate=CorridorDates.merge(base,next);
      const updated=RailCorridors.create(candidate);
      data=candidate;api=updated;saved=next;
      try{localStorage.setItem(cacheKey,JSON.stringify(saved));return true}catch{return false}
    }
    async function lookup(train,key,boardingDay,signal,progress){
      const day=CorridorDates.departureDay(seed,train,key,boardingDay);
      const checked=new Date(Date.now()+5*3600000).toISOString().slice(0,10);
      function valid(v){
        CorridorDates.accept(seed,v,train,key,boardingDay);
        check(v.day===day&&v.checked>=seed.asOf,"这份计划早于本机资料，已保留原计划");
        return v;
      }
      if(direct){
        const replies=[];
        try{
          for(let i=0;i<=7;i++){
            const q=CorridorDates.next(seed,train,day,checked,replies);
            if(q.record)return valid(q.record);
            if(signal.aborted)throw Error("查询已取消");
            progress(i===0?"正在查始发站牌…":i===1?"正在核对经停站…":i===2?"正在核对终点和日期…":"正在核对沿途换钟…");
            const params=new URLSearchParams(q);
            const bytes=await read("./corridor-query?"+params,1500000,
              {signal,cache:"no-store",headers:{"X-Atlas-Board":"1"}},15500);
            replies.push(decode(bytes));
          }
          throw Error(unavailable);
        }catch(e){
          // A web-only desktop update may run on a previous launcher.
          if(signal.aborted||replies.length||e.status!==404)throw e;
          direct=false;
        }
      }
      if(signal.aborted)throw Error("查询已取消");
      progress("正在查日期包…");
      let rows;
      try{rows=await readJSON("plans.json",{cache:"no-store",signal})}
      catch{throw Error("日期包暂时不可用，已保留本机计划。")}
      check(Array.isArray(rows)&&rows.length<=256,"日期包格式无效");
      const found=rows.filter(r=>r?.train===train&&r.day===day);
      if(!found.length&&data.trips.some(r=>r.train===train&&r.day===day))return null;
      check(found.length===1,"日期包未收录这一天。可查哈铁原表，未收录不能判断是否停运。");
      return valid(found[0]);
    }
    return {geometry,lookup,keep,extended,get api(){return api},get seed(){return seed},
      get direct(){return direct},get lineCount(){return Object.keys(seed.trackFiles).length},
      get size(){return Object.values(seed.trackFiles).reduce((n,s)=>n+s.bytes,0)},
      async offline(progress){
        for(const [i,k]of Object.keys(seed.trackFiles).entries()){
          await geometry(k);progress(i+1);
        }
      }
    };
  }
  return {open};
})();
