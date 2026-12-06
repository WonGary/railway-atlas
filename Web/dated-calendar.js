/* The browser reads immutable public editions, never a passenger record. */
const DatedCalendar = (() => {
  "use strict";
  const number=/^[A-Z]{0,3}[0-9]{1,6}$/, header=/^[a-zA-Z0-9]{12}$/, time=/^(?:[01]\d|2[0-3]):[0-5]\d$/;
  const normalize=s=>s.normalize("NFKC").trim().toUpperCase();
  const dayMs=86400000, epoch=s=>Date.parse(s+"T00:00:00Z")/dayMs;
  const clock=s=>Number(s.slice(0,2))*60+Number(s.slice(3));
  const bytesHash=async b=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",b)),
    v=>v.toString(16).padStart(2,"0")).join("");
  const memory=new Map();
  let manifest;
  function settings(){
    return manifest??=fetch("./data/dated-calendar.json").then(r=>{if(!r.ok)throw Error("排图目录读取失败");return r.json();})
      .catch(e=>{manifest=null;throw e;});
  }
  async function loadFile(meta,name) {
    const pin=meta.files[name], raw=`https://raw.githubusercontent.com/${meta.repository}/${meta.commit}/js/${name}`;
    // Some intermediary caches return partial raw blobs. Verify any mirror before parsing.
    const urls=[raw+"?blob="+pin.blob,`https://cdn.jsdelivr.net/gh/${meta.repository}@${meta.commit}/js/${name}`,
      `https://api.github.com/repos/${meta.repository}/git/blobs/${pin.blob}`];
    const cache=await globalThis.caches?.open("railway-atlas-dated-calendar-v1").catch(()=>null);
    const verify=async b=>{if(b.byteLength!==pin.bytes||await bytesHash(b)!==pin.sha256)throw Error("时刻资料校验失败");return b;};
    let cached=cache && await cache.match(raw);
    if(cached){try{return new TextDecoder("utf-8",{fatal:true}).decode(await verify(await cached.arrayBuffer()));}catch{await cache.delete(raw);}}
    for(const u of urls){
      try {
        const r=await fetch(u,{credentials:"omit",referrerPolicy:"no-referrer",signal:AbortSignal.timeout(6500)});
        if(!r.ok)throw Error(String(r.status));
        let buf;
        if(u===urls[2]){
          const obj=await r.json();
          if(obj.sha!==pin.blob||obj.encoding!=="base64"||obj.size!==pin.bytes)throw Error("Git blob mismatch");
          buf=Uint8Array.from(atob(obj.content),c=>c.charCodeAt(0)).buffer;
        }else buf=await r.arrayBuffer();
        await verify(buf);
        if(cache)await cache.put(raw,new Response(buf)).catch(()=>{});
        return new TextDecoder("utf-8",{fatal:true}).decode(buf);
      }catch{}
    }
    throw Error("没有读到校验通过的历史时刻表，请检查网络后再查。");
  }
  function memo(meta,name){
    if(!memory.has(name)){
      if(memory.size>=4)memory.delete([...memory.keys()].find(k=>k!=="station.min.csv"));
      memory.set(name,loadFile(meta,name).catch(err=>{memory.delete(name);throw err;}));
    }
    return memory.get(name);
  }
  function active(expr,date,base){
    if(!expr)return true;
    if(expr[0]==="!"||expr[0]==="停"){const v=active(expr.slice(1),date,base);return v==null?null:!v;}
    const cut=expr.indexOf("&"), lead=cut<0?expr:expr.slice(0,cut), n=epoch(date)-epoch(base);
    if(/^(?:单|双|w[1-7]+|b[01]+)$/.test(lead)){
      const rest=cut<0?true:active(expr.slice(cut+1),date,base);
      if(rest==null)return null;
      const mask=lead.slice(1);
      const bit=lead==="单"?n%2===1:lead==="双"?n%2===0:lead[0]==="w"?
        mask.includes(String(new Date(epoch(date)*dayMs).getUTCDay()||7)):mask.at(-1-n%mask.length)==="1";
      return rest&&bit;
    }
    if(cut>=0)return null;
    let inherited=base.replaceAll("-","").slice(2),match=false;
    for(const group of expr.split("|")){
      const ends=group.split("-"), full=[];
      if(ends.length>2)return null;
      for(const s of ends){
        if(!/^(?:\d{2}|\d{4}|\d{6})$/.test(s))return null;
        inherited=inherited.slice(0,6-s.length)+s;
        const iso=`20${inherited.slice(0,2)}-${inherited.slice(2,4)}-${inherited.slice(4)}`,ms=Date.parse(iso+"T00:00:00Z");
        if(!Number.isFinite(ms)||new Date(ms).toISOString().slice(0,10)!==iso)return null;
        full.push(iso);
      }
      if(full.at(-1)<full[0])return null;
      if(date>=full[0]&&date<=full.at(-1))match=true;
    }
    return match;
  }
  function aliases(h){
    const primary=h[0].slice(2,10).replace(/^0+/,""), next=h[1]||"", names=[primary];
    if(number.test(next)&&!(next.length<primary.length&&primary.startsWith(next)))
      names.push(/^\d+$/.test(next)&&next.length<primary.length?primary.slice(0,-next.length)+next:next);
    return [...new Set(names.filter(n=>number.test(n)))];
  }
  function stations(text){
    const names=new Map();
    for(const line of text.trim().split(/\r?\n/)){
      const [name,id]=line.split(",");if(!name||!id)continue;
      if(!names.has(id))names.set(id,name);else if(names.get(id)!==name)names.set(id,null);
    }
    return names;
  }
  function stops(rows,codes){
    const add=(v,p)=>{
      if(time.test(v)){let n=Math.floor(p/1440)*1440+clock(v);return n<p?n+1440:n;}
      return /^\d{1,4}$/.test(v)?p+Number(v):NaN;
    };
    if(rows.length<2||rows.length>250)return null;
    let p=null;const out=[];
    for(const [i,r] of rows.entries()){
      const n=codes.get(r[0])||(!/^[\x00-\x7f]*$/.test(r[0])?r[0]:"");
      if(!n||n.length>80||r.length<2||r.length>3)return null;
      let a=null,d=null;
      if(!i){if(r[1]||!time.test(r[2]||""))return null;d=clock(r[2]);}
      else {
        if(p==null||!r[1])return null;
        a=add(r[1],p);d=r[2]?add(r[2],a):null;
        if(!Number.isInteger(a)||a<=p||(d!==null&&!Number.isInteger(d))||(d??a)>14*1440)return null;
      }
      p=d;out.push({n,a,d});
    }
    return out.at(-1).d===null?out:null;
  }
  // The same code runs in the browser and in JavaScriptCore on the phone and Mac.
  // The archive is national. All passenger filters are applied on the device.
  function indexEdition(text,stationText,meta,base,end){
    const byCode=new Map(), stationCodes=stations(stationText);
    for(const block of text.trim().split(/\r?\n\r?\n/)){
      const lines=block.split(/\r?\n/), entries=[];
      let i=0;
      for(;i<lines.length;i++){
        const row=lines[i].split(",");
        if(!header.test(row[0]))break;
        entries.push(row);
      }
      const schedule={lines:lines.slice(i),calls:undefined};
      for(const row of entries){
        const codes=aliases(row), item={codes,rule:row[2]||"",schedule};
        for(const code of codes){
          if(!byCode.has(code))byCode.set(code,[]);
          byCode.get(code).push(item);
        }
      }
    }
    return (date,codes,from,to,departure)=>{
      const results=new Map();
      for(const item of new Set(codes.flatMap(code=>byCode.get(code)||[]))){
        const schedule=item.schedule;
        if(schedule.calls===undefined){
          schedule.calls=stops(schedule.lines.map(line=>line.split(",")),stationCodes);
          delete schedule.lines;
        }
        const calls=schedule.calls;
        if(!calls)continue;
        const pairs=[];
        for(let a=0;a<calls.length-1;a++)if(calls[a].n===from)
          for(let b=a+1;b<calls.length;b++)if(calls[b].n===to)pairs.push([a,b]);
        if(pairs.length!==1)continue;
        const [a,b]=pairs[0], dep=calls[a].d;
        if(dep==null||!Number.isFinite(epoch(date))||(departure&&(!time.test(departure)||clock(departure)!==dep%1440)))continue;
        const offset=Math.floor(dep/1440), origin=new Date((epoch(date)-offset)*dayMs).toISOString().slice(0,10);
        if(origin<base||origin>=end||active(item.rule,origin,base)!==true)continue;
        const bulletin=meta.bulletins.find(b=>b.period===base&&item.codes.some(code=>Object.hasOwn(b.services,code)));
        if(bulletin){
          const rule=bulletin.services[item.codes.find(code=>Object.hasOwn(bulletin.services,code))];
          if(!bulletin.weekdays.includes(new Date(epoch(origin)*dayMs).getUTCDay()||7)||
             JSON.stringify(rule.stops)!==JSON.stringify(calls.map(c=>c.n))||rule.start!==calls[0].d||rule.end!==calls.at(-1).a)continue;
        }
        const part=calls.slice(a,b+1).map((s,i)=>[s.n,i===0?null:s.a-offset*1440,i===b-a?null:s.d-offset*1440]);
        const key=JSON.stringify([origin,part]), passed=results.get(key);
        // A secondary number is usable for routing only if every matching record shares it.
        const common=passed?passed.codes.filter(c=>item.codes.includes(c)):item.codes;
        results.set(key,{origin,base,calls:part,codes:common});
      }
      return [...results.values()];
    };
  }
  function lookup(text,names,meta,base,day,train){
    const selected=new Set(RailLibrary.trainNames(normalize(train))), results=new Map();
    for(const block of text.trim().split(/\r?\n\r?\n/)){
      const lines=block.split(/\r?\n/), matches=[];let i=0;
      for(;i<lines.length;i++){
        const r=lines[i].split(",");if(!header.test(r[0]))break;
        if(aliases(r).some(n=>selected.has(n))&&active(r[2]||"",day,base)===true)matches.push(r);
      }
      if(!matches.length)continue;
      const s=stops(lines.slice(i).map(l=>l.split(",")),names);if(!s)continue;
      for(const row of matches){
        const codes=aliases(row), bulletin=meta.bulletins.find(b=>b.period===base&&codes.some(n=>Object.hasOwn(b.services,n)));
        if(bulletin){
          const rule=bulletin.services[codes.find(n=>Object.hasOwn(bulletin.services,n))];
          if(!bulletin.weekdays.includes(new Date(epoch(day)*dayMs).getUTCDay()||7)||
             JSON.stringify(rule.stops)!==JSON.stringify(s.map(v=>v.n))||rule.start!==s[0].d||rule.end!==s.at(-1).a)continue;
        }
        const key=JSON.stringify(s), prev=results.get(key), explicit=!!(row[2]||bulletin);
        if(!prev||(!prev.explicit&&explicit))results.set(key,{tn:codes.join("/"),s,explicit});
      }
    }
    return [...results.values()];
  }
  async function read(date,train,progress){
    const meta=await settings(),i=meta.boundaries.findIndex((v,i)=>v<=date&&date<meta.boundaries[i+1]);
    if(i<0)return {covered:false,rows:[]};
    const base=meta.boundaries[i],name="cr"+base.replaceAll("-","").slice(2)+".min.csv";
    progress?.(`正在查 ${base} 调图（首次约 ${(meta.files[name].bytes/1048576).toFixed(1)} MiB）…`);
    const [csv,stationText]=await Promise.all([memo(meta,name),memo(meta,"station.min.csv")]);
    return {covered:true,base,rows:lookup(csv,stations(stationText),meta,base,date,train),
      source:`https://github.com/${meta.repository}/blob/${meta.commit}/js/${name}`};
  }
  async function readPassengerBatch(rides,progress){
    const meta=await settings(), results=rides.map(()=>({matches:[],failed:false}));
    for(let i=0;i<meta.boundaries.length-1;i++){
      const base=meta.boundaries[i],end=meta.boundaries[i+1];
      const batch=rides.map((ride,j)=>({ride,j})).filter(({ride})=>
        ride.date>=base && epoch(ride.date)-14<epoch(end));
      if(!batch.length)continue;
      progress?.(base);
      try {
        const file="cr"+base.slice(2).replaceAll("-","")+".min.csv";
        const [data,names]=await Promise.all([memo(meta,file),memo(meta,"station.min.csv")]);
        const lookup=indexEdition(data,names,meta,base,end);
        for(const {ride,j} of batch)
          results[j].matches.push(...lookup(ride.date,RailLibrary.trainNames(ride.train),ride.from,ride.to,ride.departure||""));
      }catch{for(const {j} of batch)results[j].failed=true;}
    }
    return results;
  }
  return {read,active,indexEdition,readPassengerBatch};
})();
