// The native library stays in this browser. Only the selected service becomes a map route.
const RailLibrary = (() => {
  let current, database, restoring;
  const civil = value => typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value);

  function index(archive) {
    const native = Array.isArray(archive?.services);
    const services = native ? archive.services : archive?.timetables;
    if (archive?.version !== 1 || !Array.isArray(services) || !services.length || services.length > 100000) {
      throw new Error("请选择原生版的 library.json 或 lulutong.json。");
    }
    const stations = new Map(), lines = new Map(), ids = new Set();
    function add(map, key, value) {
      if (!map.has(key)) map.set(key, []);
      map.get(key).push(value);
    }
    for (const row of services) {
      if (!row || row.id == null || ids.has(row.id) || typeof row.train !== "string" || !Array.isArray(row.stops) ||
          row.stops.length < 2 || row.stops.length > 250 || !row.stops.every(stop => typeof stop?.station === "string" &&
          stop.station && [stop.arrival, stop.departure].some(Number.isFinite)) ||
          !(native ? civil(row.validFrom) && civil(row.validThrough) && row.validFrom <= row.validThrough : civil(row.serviceDate))) {
        throw new Error("时刻库含无效车次，原有资料已保留。");
      }
      ids.add(row.id);
      row.stops.forEach((stop, i) => add(stations, stationKey(stop.station), { row, i }));
    }
    for (const line of archive.routing?.lines || []) {
      if (typeof line.name !== "string" || !Array.isArray(line.stations) ||
          !line.stations.every(stop => typeof stop?.name === "string" && Number.isFinite(stop.kilometre))) {
        throw new Error("时刻库的线路站序不完整。");
      }
      for (const name of new Set(line.stations.map(stop => stationKey(stop.name)))) add(lines, name, line);
    }
    const trackByID = new Map((archive.routing?.lines || []).map(line => [line.id, line]));
    const routeByTrain = new Map(), trainsByLine = new Map(), servicesByTrain = new Map();
    for (const row of services) {
      for (const name of trainNames(row.train)) add(servicesByTrain, name, row);
    }
    for (const route of archive.routing?.routes || []) {
      if (typeof route.id !== "string" || !Array.isArray(route.parts)) continue;
      const train = route.id.slice(-7,-2).replace(/^0+/,"");
      add(routeByTrain,train,route);
      for (const id of new Set(route.parts.map(part => part.lineID))) {
        if (!trainsByLine.has(id)) trainsByLine.set(id, new Set());
        trainsByLine.get(id).add(train);
      }
    }
    return { services, stations, lines, trackByID, routeByTrain, trainsByLine, servicesByTrain,
      edition: String(archive.edition || ""), packageETag:archive.packageETag, native };
  }
  function storage() {
    if (!database) database = new Promise((resolve, reject) => {
      const request = indexedDB.open("railway-atlas-library", 1);
      request.onupgradeneeded = () => request.result.createObjectStore("library");
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    return database;
  }
  async function store(archive) {
    const db = await storage();
    await new Promise((resolve, reject) => {
      const tx = db.transaction("library", "readwrite");
      tx.objectStore("library").put(archive, "active");
      tx.oncomplete = resolve;
      tx.onabort = tx.onerror = () => reject(tx.error);
    });
  }
  async function loadStored() {
    const db = await storage();
    const archive = await new Promise((resolve, reject) => {
      const request = db.transaction("library").objectStore("library").get("active");
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    if (archive && !current) current = index(archive);
  }
  function restore() {
    if (current) return Promise.resolve();
    return restoring ??= loadStored().catch(error => { restoring = null; throw error; });
  }
  async function install(file,signal) {
    let archive;
    if (!file || /\.apk$/i.test(file.name)) {
      const {localPackage,desktopPackage,readPackage}=await import("./timetable-package.mjs");
      const pack=file ? localPackage(file) : await desktopPackage(signal);
      if(signal && pack.etag && pack.etag===current?.packageETag)return false;
      archive=await readPackage(pack);
      if(!file)archive.packageETag=pack.etag;
    } else {
      if (file.size > 80000000) throw new Error("时刻库上限为 80 MB。");
      archive=JSON.parse(await file.text());
    }
    const next = index(archive);
    signal?.throwIfAborted();
    if(signal && current && (next.edition<current.edition || next.services.length<current.services.length*.9))
      throw Error("路路通版次较旧或车次异常，已保留原库");
    await store(archive);
    current = next;
  }
  function runsOn(row, date) {
    return row.serviceDate ? row.serviceDate === date : row.validFrom <= date && date <= row.validThrough;
  }
  function trainNames(name) {
    const [first, ...others] = name.toUpperCase().split("/");
    return [first, ...others.map(value => /^\d+$/.test(value) ? first.slice(0, -value.length) + value : value)];
  }
  function stationKey(value) {
    return typeof value==="string" ? value.trim().replace(/([\p{Script=Han}])[\p{Zs}\t]+(?=[\p{Script=Han}])/gu,"$1") : "";
  }
  function callRanges(names,from,to,selection) {
    function visits(name,endpoint) {
      if (!name) return [endpoint];
      const key=stationKey(name),all=names.map((_,i)=>i).filter(i=>stationKey(names[i])===key);
      const marked=key!==name?all.filter(i=>names[i]===name):[];
      return marked.length?marked:all;
    }
    const starts=visits(from,0),ends=visits(to,names.length-1);
    if (selection!=null) {
      if(!Array.isArray(selection)||selection.length!==2)return [];
      const [a,b]=selection;
      return starts.includes(a)&&ends.includes(b)&&a<b?[[a,b]]:[];
    }
    return starts.flatMap(a=>ends.filter(b=>b>a).map(b=>[a,b]));
  }
  function boardingRange(ride,table) {
    if(!table||!Array.isArray(table.stops)||table.stops.length<2||table.stops.length>250||
       !civil(table.serviceDate)||typeof table.train!=="string"||!trainNames(table.train).some(n=>trainNames(ride.train).includes(n)))return null;
    const stops=table.stops, ranges=callRanges(stops.map(s=>s?.station??s?.name),ride.from,ride.to,table.selectedSection);
    const valid=ranges.filter(([a,b])=>{
      const d=stops[a]?.departure,arrival=stops[b]?.arrival;
      return Number.isInteger(d)&&d>=0&&Number.isInteger(arrival)&&arrival>d&&arrival<=14*1440&&
        StationCatalog.day(table.serviceDate,Math.floor(d/1440))===ride.date&&(!ride.departure||parseMinutes(ride.departure)===d%1440);
    });
    return valid.length===1?valid[0]:null;
  }
  function search(query, date) {
    if (!current || !query) return [];
    const key = query.trim().toUpperCase();
    return current.services.filter(row => runsOn(row, date) && trainNames(row.train).some(name => name.includes(key)));
  }
  function timetable(row, date) {
    return { ...row, routing: row.routing || plan(row), id: `library:${row.id}:${date}`, serviceDate: date, source: row.source || {
      title: `本机时刻库 · ${current.edition}`, note: `排图有效期 ${row.validFrom} 至 ${row.validThrough}。${row.flags && (row.flags[2] || row.flags[4] || row.flags[0]>=48) ? "含条件开行标记。" : ""}实际开行请核对 12306。`
    } };
  }
  function boardedTimetable({train,date,from,to,departure}, hint) {
    if (!current || hint?.routing || hint?.trip) return hint;
    const rows = new Set(trainNames(train).flatMap(number => current.servicesByTrain.get(number) || []));
    const matches = [];
    for (const row of rows) {
      if (hint && (hint.stops.length !== row.stops.length || !row.stops.every((s,i) => {
        const call = hint.stops[i];
        return stationKey(s.station) === stationKey(call.station ?? call.name) && (s.arrival ?? null) === (call.arrival ?? null)
          && (s.departure ?? null) === (call.departure ?? null);
      }))) continue;
      for (const [i] of callRanges(row.stops.map(s=>s.station),from,to,hint?.selectedSection)) {
        const stop=row.stops[i];
        if (!Number.isInteger(stop.departure) ||
            (departure && parseMinutes(departure) !== stop.departure % 1440)) continue;
        const origin = StationCatalog.day(date,-Math.floor(stop.departure / 1440));
        if (!runsOn(row,origin) || (hint && hint.serviceDate !== origin)) continue;
        matches.push({row,origin});
      }
    }
    if (matches.length > 1) throw Error("本机车次有多个匹配区间，请从时刻库选定排图和上下车站。");
    return matches.length ? {...timetable(matches[0].row,matches[0].origin),selectedSection:hint?.selectedSection} : hint;
  }
  function plan(row, library = current) {
    if (!library) return null;
    if (row.kilometreMarks?.length !== row.stops.length) return null;
    const matches = [];
    for (const train of trainNames(row.train)) {
      for (const route of library.routeByTrain.get(train) || []) {
        const nodes = [], edges = [];
        for (let i=0; i<route.parts.length; i++) {
          const part = route.parts[i], line = library.trackByID.get(part.lineID);
          const end = route.parts[i+1]?.from || route.end;
          const first = line?.stations.findIndex(s=>s.name === part.from) ?? -1;
          const last = line?.stations.findIndex(s=>s.name === end) ?? -1;
          if (first < 0 || last < 0 || first === last) { nodes.length=0; break; }
          const step = Math.sign(last-first);
          if (!nodes.length) nodes.push({station:part.from,kilometre:0});
          for (let j=first; j!==last; j+=step) {
            const dest = line.stations[j+step];
            const dx = Math.abs(dest.kilometre-line.stations[j].kilometre);
            if (!dx && dest.name === nodes.at(-1).station) continue;
            nodes.push({station:dest.name,kilometre:nodes.at(-1).kilometre+dx});
            edges.push({lineName:line.name});
          }
        }
        if (stationKey(nodes[0]?.station) !== stationKey(row.stops[0].station) || stationKey(nodes.at(-1)?.station) !== stationKey(row.stops.at(-1).station)) continue;
        let cursor=0;
        const stopIndices=[];
        for (const [index,stop] of row.stops.entries()) {
          const km=row.kilometreMarks[index]-row.kilometreMarks[0];
          while (cursor<nodes.length && (stationKey(nodes[cursor].station)!==stationKey(stop.station) || Math.abs(km-nodes[cursor].kilometre)>1)) cursor++;
          if (cursor===nodes.length) break;
          stopIndices.push(cursor++);
        }
        if (stopIndices.length === row.stops.length && stopIndices[0]===0 && stopIndices.at(-1)===nodes.length-1) {
          const match={nodes,edges,stopIndices};
          if (!matches.some(existing=>JSON.stringify(existing)===JSON.stringify(match))) matches.push(match);
        }
      }
    }
    return matches.length===1 ? matches[0] : null;
  }
  // An alias alone is insufficient. Require the same origin day, stops and times.
  function ridePlan(table, db=current) {
    if (!db || table.routingIssue || !table.stops?.length || table.timeZone && table.timeZone!=="Asia/Shanghai") return null;
    const rows=new Set(trainNames(table.train).flatMap(n=>db.servicesByTrain.get(n)||[]));
    let selected;
    for (const row of rows) {
      if (!runsOn(row,table.serviceDate) || row.stops.length!==table.stops.length ||
          !row.stops.every((s,i)=>{
            const t=table.stops[i];
            return stationKey(s.station)===stationKey(t.station??t.name) &&
              (!i || s.arrival===t.arrival) && (i===row.stops.length-1 || s.departure===t.departure);
          })) continue;
      const candidate=plan(row,db);
      if (!candidate || selected && JSON.stringify(selected)!==JSON.stringify(candidate)) return null;
      selected=candidate;
    }
    return selected || null;
  }

  // Estimate long overnight gaps only when at least three same-direction
  // daytime services have the same physical station, line and mileage sequence.
  function nightRides(route,db=current) {
    const result={}, p=route.routing;
    if (!db || !p?.nodes?.length || !p.edges || !/^[DG]/.test(route.train) ||
        p.stopIndices?.length!==route.stops.length || route.timeZone && route.timeZone!=="Asia/Shanghai") return result;
    const name=s=>stationKey(s.name??s.station);
    for (let i=0;i+1<route.stops.length;i++) {
      const a=route.stops[i], b=route.stops[i+1], start=a.departure,end=b.arrival;
      if (!Number.isInteger(start)||!Number.isInteger(end)||end-start<180||end-start>720||
          start%1440<1200&&start%1440>=180)continue;
      const midnight=(Math.floor(start/1440)+(start%1440>=1200?1:0))*1440;
      if (Math.min(end,midnight+360)-Math.max(start,midnight)<120)continue;
      const day=StationCatalog.day(route.serviceDate,Math.floor(start/1440));
      const left=p.stopIndices[i],right=p.stopIndices[i+1];
      if (!p.nodes[left]||!p.nodes[right]||right<=left+1||name(p.nodes[left])!==name(a)||name(p.nodes[right])!==name(b))continue;
      const total=p.nodes[right].kilometre-p.nodes[left].kilometre;
      if (!Number.isFinite(total)||total<80) continue;
      const samples=new Map();
      for (const {row,i:m} of db.stations.get(name(a))||[]) {
        if (row.train[0]!==route.train[0]||!runsOn(row,day)) continue;
        const n=row.stops.findIndex((s,k)=>k>m&&name(s)===name(b));
        if(n<0||!row.kilometreMarks||Math.abs(row.kilometreMarks[n]-row.kilometreMarks[m]-total)>1) continue;
        const d=row.stops[m].departure,t=row.stops[n].arrival;
        if(!Number.isInteger(d)||!Number.isInteger(t)||d<360||t>1320||t<=d)continue;
        const other=plan(row,db);
        if(!other)continue;
        const l=other.stopIndices[m],r=other.stopIndices[n];
        if(r-l!==right-left || !other.nodes.slice(l,r+1).every((node,k)=>
          node.station===p.nodes[left+k].station &&
          node.kilometre-other.nodes[l].kilometre===p.nodes[left+k].kilometre-p.nodes[left].kilometre &&
          (k===r-l || other.edges[l+k].lineName===p.edges[left+k]?.lineName)))continue;
        samples.set(row.train,t-d);
      }
      const list=[...samples.values()].sort((a,b)=>a-b),count=list.length;
      if(count<3)continue;
      const typical=(list[(count-1)>>1]+list[count>>1])/2, extra=end-start-typical;
      if(extra<90||extra<typical*.6||total*60/typical>350)continue;
      const fraction=n=>(n.kilometre-p.nodes[left].kilometre)/total;
      const anchor=p.nodes.slice(left+1,right).filter(n=>!n.station.endsWith("所")&&fraction(n)>0&&fraction(n)<1)
        .sort((a,b)=>Math.abs(fraction(a)-.5)-Math.abs(fraction(b)-.5))[0];
      if(anchor)result[i]={running:typical*60,wait:extra*60,fraction:fraction(anchor),near:anchor.station,count};
    }
    return result;
  }
  async function fromMac() {
    // The URL opens the installed app. Only a short-lived, explicit request can
    // read its public timetable, never the passport or configuration.
    const nonce=crypto.randomUUID(), link=document.createElement("a");
    link.href=`railwayatlas://timetable-sync/${nonce}`;link.click();
    const until=Date.now()+90000;
    while (Date.now()<until) {
      await new Promise(resolve=>setTimeout(resolve,900));
      try {
        const response=await fetch(`http://127.0.0.1:18765/timetable/${nonce}`,
          {credentials:"omit",cache:"no-store",signal:AbortSignal.timeout(12000)});
        if (response.ok) return new File([await response.blob()],"lulutong.json");
      } catch {}
    }
    throw Error("未连接到本机 App。可以导入官网 APK 或本机的 lulutong.json。");
  }
  return { index, install, restore, search, ridePlan, nightRides, runsOn, timetable, boardedTimetable, plan, trainNames, stationKey, callRanges, boardingRange, fromMac, get current() { return current; } };
})();
