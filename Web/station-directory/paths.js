/* Dated train geometry shared by journeys, the passport and postcards. */
const RailPaths = (() => {
  const base = new URL("station-directory/paths/", document.baseURI);
  const files = new Map();
  const hosted = globalThis.atlasHostedRouting;
  const sameEdition = hosted && hosted.edition === globalThis.atlasPathManifest?.edition
      && (globalThis.RoamFeed || hosted.edition === globalThis.atlasRailDirectory?.edition);
  const knownNumbers = sameEdition && Array.isArray(hosted.numbers) ? new Set(hosted.numbers) : null;
  const rowIndexes = new WeakMap();
  const shapesByGroup = new WeakMap();
  function legAt(group, index) {
    if (index < 0) return [];
    let cache = shapesByGroup.get(group);
    if (!cache) { cache = new Map(); shapesByGroup.set(group, cache); }
    if (!cache.has(index)) cache.set(index, decode(group.paths[index]));
    return cache.get(index);
  }
  function rowsFor(group, numbers) {
    let index = rowIndexes.get(group);
    if (!index) {
      index=new Map();
      for (const [primary,rows] of Object.entries(group.trains)) for (const row of rows) {
        const candidate={primary,row};
        for (const name of new Set([primary,...row.a.flatMap(entry=>entry[0])])) {
          if (!index.has(name)) index.set(name,[]);
          index.get(name).push(candidate);
        }
      }
      rowIndexes.set(group,index);
    }
    return new Set([...numbers].flatMap(n=>index.get(n)||[]));
  }
  function read(name) {
    if (!files.has(name)) {
      const url = new URL(name, base);
      // On a first visit the user can pick a train before the worker controls this page.
      const saveFirstRide = /^(?:\.\.\/sections\/)?[A-Z0-9]+-[0-9a-f]{12}\.json$/.test(name)
        && globalThis.navigator?.serviceWorker && !navigator.serviceWorker.controller && globalThis.caches
        && url.hostname !== "appassets.androidplatform.net";
      const request = fetch(url).then(async response => {
        if (!response.ok) throw Error(`路线资料未能读取（${response.status}）。`);
        const copy = saveFirstRide && !response.redirected ? response.clone() : null;
        const data = await response.json();
        if (copy) {
          try { await (await caches.open("railway-atlas-detail-0.7.0")).put(url, copy); }
          catch { /* A full cache still permits this journey online. */ }
        }
        return data;
      }).catch(error => { files.delete(name); throw error; });
      if (files.size > 32) files.delete([...files.keys()].find(k => k !== "index.json"));
      files.set(name, request);
    }
    return files.get(name);
  }
  function decode(text) {
    const points = [];
    let lon = 0, lat = 0, offset = 0;
    function delta() {
      let value = 0, shift = 0;
      while (offset < text.length && shift <= 30) {
        const c = text.charCodeAt(offset++) - 63;
        if (c < 0 || c > 63) break;
        value |= (c & 31) << shift;
        if (c < 32) return (value >>> 1) ^ -(value & 1);
        shift += 5;
      }
      throw Error("线路坐标不完整。");
    }
    while (offset < text.length) {
      lon += delta(); lat += delta();
      if (Math.abs(lon) > 18000000 || Math.abs(lat) > 9000000) throw Error("线路坐标无效。");
      points.push([lat / 100000, lon / 100000]);
    }
    return points;
  }
  function metres(a,b) {
    return Math.hypot(a[0]-b[0], (a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360))*111195;
  }
  function gapsFor(stops, legs) {
    const gaps = [];
    for (let i=0; i<stops.length-1; i++) {
      if (!legs[i] || legs[i].length<2) gaps.push(`${stops[i].name} → ${stops[i+1].name}`);
      else if (i && legs[i-1]?.length>=2 && metres(legs[i-1].at(-1),legs[i][0])>120)
        gaps.push(`${stops[i].name}站内衔接`);
    }
    return gaps;
  }
  function outsideSection(legs, from, to) {
    return legs.filter((part, i) => (i < from || i >= to) && part?.length >= 2);
  }
  function sectionPlan(plan, from, to) {
    const first = plan?.stopIndices?.[from], last = plan?.stopIndices?.[to];
    if (!plan?.nodes?.[first] || !plan.nodes[last] || !Array.isArray(plan.edges)) return null;
    return {...plan,nodes:plan.nodes.slice(first,last+1).map(n=>({...n,kilometre:n.kilometre-plan.nodes[first].kilometre})),
      edges:plan.edges.slice(first,last),stopIndices:plan.stopIndices.slice(from,to+1).map(i=>i-first)};
  }
  function routingKey(plan) {
    if (!Array.isArray(plan?.nodes) || plan.nodes.length<2 || !Array.isArray(plan.edges) ||
        plan.edges.length!==plan.nodes.length-1 || !plan.nodes.every(n=>n?.station && Number.isFinite(n.kilometre))) return null;
    return plan.nodes.map((n,i) => `${n.station}\t${n.kilometre}\t${plan.edges[i]?.lineName || ""}`).join("\n");
  }
  function sameRouting(left, right) {
    const key = routingKey(left);
    if (key === null || key !== routingKey(right)) return false;
    const a=left.stopIndices, b=right.stopIndices;
    return (!a && !b) || (Array.isArray(a) && Array.isArray(b) && a.length===b.length && a.every((n,i)=>n===b[i]));
  }
  async function fingerprint(plan) {
    const string = routingKey(plan);
    if (string === null) return null;
    const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(string));
    return Array.from(new Uint8Array(bytes), b=>b.toString(16).padStart(2,"0")).join("");
  }
  let timetableDays;
  async function datedCalls(train,date) {
    const meta=globalThis.atlasPathManifest, dir=globalThis.atlasRailDirectory;
    if(!meta||!dir||meta.edition!==dir.edition)return {covered:false,rows:[]};
    if(!timetableDays)timetableDays=new Set(Object.values(dir.calendars).flat());
    const day=date.replaceAll("-","");
    if(!timetableDays.has(day))return {covered:false,rows:[]};
    const numbers=new Set(RailLibrary.trainNames(train)), rows=[], seen=new Set();
    const groups=new Set([...numbers].flatMap(n=>meta.aliases[n]||[n.replace(/\d+$/,d=>String(Math.floor(Number(d)/100)))]));
    for(const key of groups){
      if(!meta.groups[key])continue;
      const group=await read(meta.groups[key]);
      for(const {primary,row} of rowsFor(group,numbers)){
        if(seen.has(row.id)||!dir.calendars[row.c].includes(day))continue;
        if(!numbers.has(primary)&&!row.a.some(([aliases,start,end])=>start<=date&&date<=end&&aliases.some(n=>numbers.has(n))))continue;
        seen.add(row.id);rows.push({tn:primary,s:row.s.map(([id,a,d])=>({n:dir.names[id],a,d})),explicit:true});
      }
    }
    return {covered:true,rows,base:meta.edition,gtfs:true,source:new URL("index.json",base).href};
  }
  async function indexed({train, date, stops, routing, trip, from, to, boarding = false, departure, selectedSection, originDate}) {
    const manifest=globalThis.atlasPathManifest, directory=globalThis.atlasRailDirectory;
    const compact=manifest && directory && manifest.edition===directory.edition;
    const meta=compact ? manifest : await read("index.json");
    if (meta.version !== 1) throw Error("请更新线路资料。");
    const numbers = new Set(RailLibrary.trainNames(String(train).trim().toUpperCase()));
    if (knownNumbers && ![...numbers].some(number=>knownNumbers.has(number)))
      throw Error(`这版时刻库未收录 ${train || "该车次"}。`);
    const groups = [...new Set([...numbers].flatMap(n => compact ?
      (meta.aliases[n] || [n.replace(/\d+$/, digits=>String(Math.floor(Number(digits)/100)))]).filter(k=>meta.groups[k]) : meta.lookup[n]||[]))];
    if (!groups.length) throw Error(`这版时刻库未收录 ${train || "该车次"}。`);
    const [signature, loaded] = await Promise.all([fingerprint(routing), Promise.all(groups.map(g => read(meta.groups[g])))]);
    if (routing && (routing.nodes || routing.edges) && !signature) throw Error("所选时刻表的经由线路不完整。");
    const matches = [];
    let known = false;
    for (const group of loaded) for (const {primary,row} of rowsFor(group,numbers)) {
      known = true;
      if (trip && trip !== row.id) continue;
      if (!numbers.has(primary) && !row.a.some(([aliases]) => aliases.some(n=>numbers.has(n)))) continue;
      if (signature && row.r && signature !== row.r) continue;
      if (signature && !row.r) continue;
      const names = row.s.map(([id])=>(compact ? directory : meta).names[id]);
      if (stops && (stops.length !== names.length || !stops.every((s,i)=> {
        const a=s.arrival??null, d=s.departure??null;
        return RailLibrary.stationKey(s.station??s.name)===RailLibrary.stationKey(names[i]) && (!i || a===row.s[i][1]) && (i+1===names.length || d===row.s[i][2]);
      }))) continue;
      const pairs = RailLibrary.callRanges(names,from,to,selectedSection).filter(([a])=>{
        const minute=row.s[a][2];
        if(!Number.isInteger(minute)||(departure&&parseMinutes(departure)!==minute%1440))return false;
        const day=boarding?StationCatalog.day(date,-Math.floor(minute/1440)):date;
        return day&&(!originDate||originDate===day)&&(compact?directory:meta).calendars[row.c].includes(day.replaceAll("-",""));
      });
      if (pairs.length!==1) continue;
      const [a,b]=pairs[0], minute=row.s[a][2];
      if (departure && parseMinutes(departure)!==minute%1440) continue;
      const origin = boarding ? StationCatalog.day(date,-Math.floor(minute/1440)) : date;
      if (!origin || !(compact ? directory : meta).calendars[row.c].includes(origin.replaceAll("-",""))) continue;
      if (!numbers.has(primary) && !row.a.some(([aliases,s,e])=>s<=origin && origin<=e && aliases.some(n=>numbers.has(n)))) continue;
      matches.push({row,primary,names,group,a,b,origin});
    }
    if (!known) throw Error(`这版时刻库未收录 ${train || "该车次"}。`);
    if (matches.length!==1) throw Error(matches.length ? "该日期有多份排图，请选定具体车次。" : "该日期、站序或时刻与路线资料不符。");
    const {row,primary,names,group,a,b,origin}=matches[0];
    const sectionNames=names.slice(a,b+1);
    const legs=row.p.slice(a,b).map(idx => legAt(group, idx));
    const selectedStops=row.s.slice(a,b+1).map(([,arrival,departure],i)=>({name:sectionNames[i],arrival,departure}));
    const gaps=gapsFor(selectedStops,legs);
    const asked=String(train || "").toUpperCase().split("/");
    let publicTrain=primary;
    for(const [keys,start,end] of row.a) {
      if(start>origin || end<origin) continue;
      if(asked.length===1 && keys.includes(asked[0])) {publicTrain=keys.find(n=>n===asked[0]);break;}
      if(asked.length>1 && asked.length===keys.length && new Set(asked).size===keys.length && keys.every(n=>asked.includes(n))) {publicTrain=keys.join("/");break;}
    }
    return {id:`national:${row.id}:${origin}`,trip:row.id,train:train || primary,publicTrain,serviceDate:origin,
      stops:selectedStops,
      referenceLegs:row.p.flatMap((idx,i) => {
        if (i >= a && i < b) return [];
        try { const leg=legAt(group,idx); return leg.length >= 2 ? [leg] : []; }
        catch { return []; }
      }),
      legs,stopCoordinates:sectionNames.map((_,i)=>legs[i]?.[0] || legs[i-1]?.at(-1) || null),
      geometryAvailable:!gaps.length, gaps, routing:from||to ? sectionPlan(routing,a,b) : routing,
      source:{title:"全国铁路车次径路 · "+meta.edition,note:"China Railway GTFS · Jeremy Gao / © OpenStreetMap contributors"},
      geometryKinds:row.k.slice(a,b), indexed:true};
  }
  async function find(query) {
    const {routing,from,to,stops,trip,date,boarding,departure}=query;
    const names=stops?.map(s=>s.station??s.name);
    if (!routing || !names || typeof RailSectionRouter==="undefined" || !RailSectionRouter.valid(routing,names)) return indexed(query);
    let national, indexedError;
    try {
      national=await indexed(query);
      if (national.geometryAvailable) return national;
    } catch (error) { indexedError=error; }
    // A caller selecting an explicit dated public trip must keep its identity.
    if (!national && trip) throw indexedError;
    const pairs=RailLibrary.callRanges(names,from,to,query.selectedSection).filter(([a])=>{
      const d=stops[a].departure;
      return Number.isInteger(d)&&(!departure||parseMinutes(departure)===d%1440)&&
        (!query.originDate||query.originDate===(boarding?StationCatalog.day(date,-Math.floor(d/1440)):date));
    });
    if (pairs.length!==1) throw Error("请核对乘车区间和站序。");
    const [a,b]=pairs[0],minute=stops[a].departure;
    if (!Number.isInteger(minute) || (departure && parseMinutes(departure)!==minute%1440))
      throw Error("上车时刻与所选排图不符。");
    const origin=boarding ? StationCatalog.day(date,-Math.floor(minute/1440)) : date;
    if (!origin || (query.originDate && query.originDate!==origin)) throw Error("乘车日期与所选排图不符。");
    const calls=stops.map((s,i)=>({name:names[i],arrival:s.arrival??null,departure:s.departure??null}));
    let seed=national;
    if (national && (from || to)) seed=await indexed({...query,from:null,to:null,date:origin,boarding:false,departure:null,selectedSection:null});
    const existing=seed?.legs||[];
    const meta=(sameEdition && hosted.sections?.version===1) ? hosted.sections : await read("../sections/index.json");
    if (meta.version!==1) throw Error("请更新线路分段图集。");
    const files=RailSectionRouter.lineFiles(routing,meta.files);
    const filenames = new Set(Object.values(files).map(entry => entry.file));
    const buckets = Object.fromEntries(await Promise.all(Array.from(filenames, async file => {
      const embedded = sameEdition ? hosted.buckets?.[file] : null;
      return [file, embedded ?? await read("../sections/" + file).catch(() => ({}))];
    })));
    const full=RailSectionRouter.complete(routing,names,files,buckets,decode,existing);
    const legs=full.slice(a,b),selected=calls.slice(a,b+1),gaps=gapsFor(selected,legs);
    return {...national,id:national?.id??query.id??`routed:${query.train}:${origin}`,train:query.train,serviceDate:origin,
      stops:selected,legs,gaps,geometryAvailable:!gaps.length,indexed:true,
      routing:(from||to) ? sectionPlan(routing,a,b) : routing,referenceLegs:outsideSection(full,a,b),
      stopCoordinates:selected.map((_,i)=>legs[i]?.[0]??legs[i-1]?.at(-1)??null),
      geometryKinds:full.map((p,i)=>existing[i]?.length ? seed.geometryKinds[i] : p.length ? 4 : 0).slice(a,b),
      source:national?.source??{title:"路路通经由 · 随包线路几何",note:"China Railway GTFS · Jeremy Gao / © OpenStreetMap contributors"}};
  }
  return {find,datedCalls,decode,gapsFor,sameRouting,outsideSection,sectionPlan};
})();
