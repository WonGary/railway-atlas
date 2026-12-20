/* Public timetables only. Local tickets and station queries never enter these requests. */
(() => {
  "use strict";
  const primary = new URL("data/roam/index.json",document.baseURI).href;
  const original = new URL("station-directory/national.js",document.baseURI).href;
  const hosted = "https://wongary.github.io/railway-atlas/station-directory/national.js";
  const settingsKey = "railway-atlas-public-source-v1", cacheKey = "railway-atlas-roam-v1";
  const empty = {edition:"",names:[],coordinates:[],lines:[],trains:[],calendars:[]};
  globalThis.atlasRailDirectory = empty;
  let generation = 0, active, completed, current, source = primary, updatedAt = 0, running = false;
  let message = "正在读取全国站表…";
  function check(condition) {
    if (!condition) throw Error("资料格式、版次或校验值不匹配");
  }
  function address(input) {
    const parsed = new URL(input, document.baseURI);
    check((parsed.protocol === "https:" || parsed.origin === location.origin) &&
      !parsed.username && !parsed.password && !parsed.search && !parsed.hash &&
      (parsed.pathname.endsWith(".json") || parsed.href === original || parsed.href === hosted));
    return parsed.href;
  }
  async function header(d) {
    check(d && d.edition === globalThis.atlasPathManifest?.edition &&
      Array.isArray(d.names) && d.names.length > 0 && d.names.length <= 30000 &&
      d.names.every(s=>typeof s === "string" && s.length <= 120 && !/[<>]/.test(s)) &&
      Array.isArray(d.coordinates) && d.coordinates.length === d.names.length &&
      d.coordinates.every(p=>Array.isArray(p) && p.length===2 && p.every(Number.isFinite) && Math.abs(p[0])<=90 && Math.abs(p[1])<=180) &&
      Array.isArray(d.calendars) && d.calendars.length && d.calendars.every(c=>Array.isArray(c) && c.length && c.every(day=>/^\d{8}$/.test(day))) &&
      Array.isArray(d.lines) && d.lines.every(l=>Array.isArray(l) && typeof l[0]==="string" && !/[<>]/.test(l[0]) &&
        Array.isArray(l[1]) && l[1].every(s=>Array.isArray(s) && typeof s[0]==="string" && !/[<>]/.test(s[0]) && Number.isFinite(s[1]))));
  }
  async function validateEncoding(d) {
    await header(d);
    check(await hash(JSON.stringify([d.names,d.calendars]))===globalThis.atlasRoamEncoding);
    // Repair known feed errors before the first batch is shown, including cached data.
    const owners=new Map(), corrections=globalThis.atlasStationCorrections;
    d.names.forEach((name,i)=>{
      const item=corrections?.[name];
      if (Array.isArray(item) && d.coordinates[i].every((x,j)=>x===item[0][j]))
        d.coordinates[i]=item[1].slice();
      const key=d.coordinates[i].join(",");
      check(!owners.has(key) || owners.get(key)===name);
      owners.set(key,name);
    });
  }
  function validateRows(d,rows,seen) {
    check(Array.isArray(rows) && rows.length && rows.length<=50000);
    for(const [train,calendar,stops,trip] of rows) {
      check(typeof train==="string" && train.length>0 && train.length<=64 && !/[<>]/.test(train) &&
        typeof trip==="string" && trip.length>0 && trip.length<=128 && !/[<>]/.test(trip) && !seen.has(trip) &&
        Number.isInteger(calendar) && d.calendars[calendar] && stops.length>=2 && stops.length<=512 &&
        stops.every(([n,a,b])=>Number.isInteger(n) && d.names[n] && Number.isInteger(a) && Number.isInteger(b) &&
          a>=0 && b>=0 && a<=43200 && b<=43200));
      // Older station snapshots sometimes put a pre-midnight arrival on
      // the departure day. Correct only a uniquely bounded one-day error.
      for(let i=1;i<stops.length;i++){
        const call=stops[i],previous=stops[i-1][2];
        if(i+1<stops.length && call[1]>call[2] && previous<call[1]-1440 && call[1]-1440<=call[2])
          call[1]-=1440;
        check(call[1]>previous && (i+1===stops.length || call[1]<=call[2]));
      }
      seen.add(trip);
    }
  }
  async function read(url, signal, limit=5000000) {
    const timer = new AbortController();
    const abort = () => timer.abort(), deadline = setTimeout(abort, 14000);
    if (signal.aborted) abort();
    signal.addEventListener("abort",abort,{once:true});
    try {
      const res = await fetch(url, {signal:timer.signal, credentials:"omit", referrerPolicy:"no-referrer",
        cache:"no-cache",redirect:"error"});
      if (!res.ok) throw Error("HTTP " + res.status);
      check(Number(res.headers.get("content-length")) <= limit);
      const reader = res.body.getReader(), decoder = new TextDecoder("utf-8",{fatal:true});
      let bytes = 0, text = "";
      while (true) {
        const {done,value} = await reader.read();
        if (done) break;
        bytes += value.byteLength;
        if (bytes>limit) { await reader.cancel(); throw Error("公共资料过大"); }
        text += decoder.decode(value,{stream:true});
      }
      return text+decoder.decode();
    } finally {
      clearTimeout(deadline);
      signal.removeEventListener("abort",abort);
    }
  }
  async function hash(text) {
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
    return [...new Uint8Array(digest)].map(v=>v.toString(16).padStart(2,"0")).join("");
  }
  function status(text) {
    message = text;
    document.querySelectorAll("[data-roam-status]").forEach(node=>{node.textContent=text;});
  }
  function publish(data,done,serial) {
    if (serial!==generation) return;
    current = globalThis.atlasRailDirectory = data;
    if (done) completed = current;
    window.dispatchEvent(new CustomEvent("atlas-directory",{detail:{data,done,serial}}));
  }
  async function download(url, signal, serial) {
    const raw = await read(url,signal);
    const packed = url===hosted || url===original;
    const parsed = JSON.parse(packed ? raw.replace(/^\s*globalThis\.atlasRailDirectory\s*=\s*/,"").replace(/;\s*$/,"") : raw);
    await validateEncoding(parsed);
    const seen = new Set();
    if (Array.isArray(parsed.trains)) {
      validateRows(parsed,parsed.trains,seen);
      return parsed;
    }
    const {parts,count,schema,...meta}=parsed;
    check(schema===1 && Array.isArray(parts) && parts.length>0 && parts.length<=64 &&
      Number.isInteger(count) && count>0 && count<=50000 && parts.reduce((n,p)=>n+p.rows,0)===count);
    const rows = [];
    for (let i=0; i<parts.length; i+=2) {
      const pieces = await Promise.all(parts.slice(i,i+2).map(async part=>{
        check(/^trains-[a-f0-9]{16}\.json$/.test(part.file) && /^[a-f0-9]{64}$/.test(part.sha256));
        const text = await read(new URL(part.file,url),signal,1500000);
        check(await hash(text)===part.sha256);
        const rows=JSON.parse(text);
        check(rows.length===part.rows);
        return rows;
      }));
      if (signal.aborted || serial!==generation) throw Error("请求已取消");
      for (const piece of pieces) {
        validateRows(meta,piece,seen);
        for(const row of piece) rows.push(row);
      }
      status(meta.edition+" · 正在读取 "+rows.length+" / "+count+" 条车次");
      if (!completed && rows.length<count && url===primary) publish({...meta,trains:rows.slice()},false,serial);
      await new Promise(resolve=>setTimeout(resolve,0));
    }
    check(rows.length===count);
    return {...meta,trains:rows};
  }
  async function cacheRead(url) {
    if (!globalThis.caches) return;
    const cached = await (await caches.open(cacheKey)).match(url);
    if (!cached) return;
    const data=await cached.json();
    await validateEncoding(data); validateRows(data,data.trains,new Set());
    return data;
  }
  async function refresh(input=source,cacheOnly=false) {
    let url;
    try {url=address(input);}
    catch {status("请输入不含账号、参数或密钥的 HTTPS JSON 地址。");return false;}
    const serial=++generation;
    active?.abort();
    active=new AbortController();
    const {signal}=active;
    running=true;
    status(completed ? "正在检查全国时刻更新…" : "正在读取全国站表…");
    if (!completed) {
      const cached=await cacheRead(url).catch(()=>null);
      if (serial!==generation) return false;
      if (cached) {publish(cached,true,serial);status("已用缓存 · 正在检查更新…");}
    }
    if(cacheOnly && completed){running=false;status("已使用本机保存的时刻表");return true;}
    if(cacheOnly && url!==primary && url!==original){return refresh(primary,true)}
    let data, fallback=false;
    try {
      try {data=await download(url,signal,serial);}
      catch(err) {
        if (url!==primary || signal.aborted || completed) throw err;
        data=await download(original,signal,serial);
        fallback=true;
      }
      if (serial!==generation) return false;
      const label=(fallback?"备用站表 · ":"全国快照 · ")+data.edition+" · "+data.trains.length.toLocaleString()+" 条车次";
      status(label+" · 正在保存");
      let stored=false;
      try {
        const store=await caches.open(cacheKey);
        if (serial===generation) {
          await store.put(url,new Response(JSON.stringify(data),{headers:{"Content-Type":"application/json"}}));
          stored=true;
        }
      } catch {}
      if (serial!==generation) return false;
      source=url; updatedAt=Date.now();
      if(stored) try {localStorage.setItem(settingsKey,url);} catch {}
      status(label+(stored?" · 已缓存":" · 离线缓存不可用"));
      publish(data,true,serial);
      return true;
    } catch (error) {
      if (serial!==generation) return false;
      const kept=completed || current;
      if (!completed && !current && url!==primary) {
        status("所选来源不可用，改读本站资料。");
        return refresh(primary);
      }
      status((kept ? (completed ? "保留上次完整快照" : "只载入部分车次") + " · "+kept.trains.length+" 条 · " : "")+
        "刷新失败，"+(error.name==="AbortError"?"连接超时":error.message));
      window.dispatchEvent(new CustomEvent("atlas-directory-error"));
      return false;
    } finally {if(serial===generation) running=false;}
  }
  function setup() {
    try {source=address(localStorage.getItem(settingsKey) || primary);} catch {}
    const picker=document.getElementById("roamPreset"), url=document.getElementById("roamURL");
    const presets=[["本站 · 全国分片",primary],["本站 · 完整快照",original],["铁道漫游正式站 · 全国快照",hosted],["自定义 JSON",""]];
    for (const [label,value] of presets) picker.add(new Option(label,value));
    picker.value=presets.some(p=>p[1]===source) ? source : "";
    url.value=source;
    picker.onchange=()=>{url.value=picker.value; if(!picker.value)url.focus();};
    url.oninput=()=>{picker.value=presets.some(p=>p[1]===url.value)?url.value:"";};
    document.getElementById("roamApply").onclick=()=>refresh(url.value.trim());
    document.getElementById("roamReset").onclick=()=>{picker.value=url.value=primary;refresh(primary);};
    const toggle=document.getElementById("autoPublicFeed"), key="atlas-auto-stream";
    const online=()=>navigator.onLine && globalThis.RailOffline?.onlineMode()!==false;
    toggle.checked=localStorage.getItem(key)!=="off";
    let periodic=false;
    const checkAge=()=>{
      if(!toggle.checked || !online()){if(periodic)active?.abort();return}
      if(!document.hidden && !running && Date.now()-updatedAt>6*3600e3){
        periodic=true;void refresh().finally(()=>{periodic=false});
      }
    };
    toggle.onchange=()=>{localStorage.setItem(key,toggle.checked?"on":"off");checkAge()};
    window.addEventListener("atlas-network-mode",checkAge);
    document.addEventListener("visibilitychange",checkAge);
    window.addEventListener("online",()=>{if (!running) void refresh();});
    setInterval(checkAge,3600e3);
    void refresh(source,!online() || !toggle.checked);
  }
  globalThis.RoamFeed = {setup,refresh,get data(){return current;},get complete(){return !!completed;},
    get source(){return source;}, get message(){return message;}};
})();
