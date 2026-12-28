const StationMapBoard = (() => {
  let coordinates, points, overlay, indexedCorridor, entryLoad;
  function loadEntries() {
    if (!entryLoad) entryLoad=fetch("station-directory/line-entry-pins.json").then(async response=>{
      if(!response.ok) throw Error(String(response.status));
      const file=await response.json(), store=positions();
      if(file.schema!==1 || file.edition!==globalThis.atlasRailDirectory.edition || !Array.isArray(file.rows)) return false;
      for (const {n,p} of file.rows) if(typeof n==="string" && !store.has(n) && Array.isArray(p) && p.length===2 &&
        p.every(Number.isFinite) && p[0]>0 && p[0]<65 && p[1]>65 && p[1]<145) store.set(n,p);
      refresh();return true;
    }).catch(()=>{entryLoad=null;return false;});
    return entryLoad;
  }
  function positions() {
    if (!coordinates) {
      coordinates=new Map();
      const {names,coordinates:locations}=globalThis.atlasRailDirectory;
      names.forEach((name,i)=>{
        const p=locations[i];
        if (p && Math.abs(p[0])>1 && Math.abs(p[1])>1) coordinates.set(name,p);
      });
    }
    if (state.corridor && state.corridor!==indexedCorridor) {
      for (const node of state.corridor.nodes || []) {
        if (node.vertex==null || coordinates.has(node.name)) continue;
        const p=state.corridor.points[node.vertex];
        if (p) coordinates.set(node.name,[p[1],p[0]]);
      }
      indexedCorridor=state.corridor;
    }
    return coordinates;
  }
  function railPoint(name,p,group) {
    const marker=L.circleMarker(p,{radius:4.5,weight:2,color:"#764322",fillColor:"#ffe1a4",fillOpacity:1,bubblingMouseEvents:false});
    const title=document.createElement("span");title.textContent=name;
    marker.bindTooltip(title);
    MapHit.bind(marker,()=>selectStation(name,{pan:false}));
    marker.addTo(group);
  }
  function setup(map) {
    function prime() {
      if(globalThis.CNRailMapBridge)void CNRailMapBridge.prime(positions(),StationPanel.national.stations).then(()=>{refresh();if($("stationSearch")?.value)renderDirectory()}).catch(()=>{});
    }
    if (globalThis.atlasRailDirectory?.names.length) prime();
    window.addEventListener("atlas-directory",({detail})=>{
      if (!detail.done) return;
      coordinates=null; entryLoad=null;
      prime(); void loadEntries(); refresh(); reload();
    });
    points=L.layerGroup().addTo(map); overlay=L.layerGroup().addTo(map);
    map.on("moveend zoomend",refresh);
    refresh();
    void loadEntries();
  }
  function refresh() {
    if (!points) return;
    points.clearLayers();
    if (!AtlasPrefs.value.showsStations || !$("showRail").checked) { overlay.clearLayers(); return; }
    if (state.map.getZoom()<10) return;
    const bounds=state.map.getBounds();
    for (const [name,p] of positions()) if (bounds.contains(p)) railPoint(name,p,points);
  }
  function mount(parent,name,previous=null) {
    if (!name) return;
    const root=document.createElement("section");root.dataset.stationDirectory=name;
    if (previous) previous.replaceWith(root);
    else parent.prepend(root);
    StationPanel.mount(root,name,{library:RailLibrary.current,coordinate:n=>positions().get(n),
      locate:(rows,title,names,fit,date)=>LineFocus.directory(title,rows,names,fit,date),
      endLine:LineFocus.endDirectory,trainAction:openStationTrain,
      history:{read:DatedCalendar.readStationTrain,open(train,origin){
        setWorkspaceView("experiences");setExperiencePage("passport");setWorkspaceOpen(true);
        $("datedTimetable").open=true;
        $("datedTimetableDay").value=origin;
        $("datedTimetableNumber").value=train;
        $("datedTimetableForm").requestSubmit();
        $("datedTimetable").scrollIntoView({block:"start"});
      }}});
    const share=document.createElement("button");
    if(globalThis.CNRailMapBridge)void CNRailMapBridge.reverse(root,name,positions().get(name)).catch(()=>{});
    share.type="button";share.className="text-button";share.textContent="复制本站链接";
    share.onclick=()=>JourneyKeepsakes.copyPlace("station",name);
    root.append(share);
    if (location.origin==="http://127.0.0.1:18763") appendOriginalStationLookup(root,name);
  }
  function focus(name) {
    const p=positions().get(name);
    if (p) state.map.setView(p,Math.max(11,state.map.getZoom()),{animate:false});
    else {
      const center=state.map.getCenter(), zoom=state.map.getZoom();
      void loadEntries().then(ok=>{
        const found=ok && positions().get(name);
        if(found && state.selectedStation===name && !state.playbackVisible && state.map.getZoom()===zoom && state.map.getCenter().equals(center))
          state.map.setView(found,Math.max(11,zoom),{animate:false});
      });
    }
  }
  function reload() {
    const old=document.querySelector("#infoContent [data-station-directory]");
    if (old) {
      LineFocus.endDirectory();
      mount(old.parentNode,old.dataset.stationDirectory,old);
    }
  }
  return {setup,mount,focus,refresh,reload,coordinate:name=>positions().get(name)};
})();

function showStationBoard(raw) {
  const name=raw.trim();
  if (!name) { showToast("请先输入站名。");return; }
  selectStation(StationCatalog.resolve(name,StationPanel.national));
}

// The user's desktop companion supplies same-origin access to the original HTTP feeds.
function appendOriginalStationLookup(parent, name) {
  const section=document.createElement("section"), start=document.createElement("button"), result=document.createElement("div");
  start.textContent="查询中国铁路地图原站"; section.append(start,result);parent.append(section);
  const get=async path=>{
    const response=await fetch("/station-feed/"+path,{cache:"no-store"});
    if (!response.ok) throw Error("原站暂时无法连接。");
    return response.json();
  };
  function row(parent,label,load) {
    const details=document.createElement("details"), summary=document.createElement("summary");
    summary.textContent=label;details.append(summary);parent.append(details);
    details.ontoggle=async()=>{
      if (!details.open || details.childElementCount>1) return;
      const text=document.createElement("div");text.style.whiteSpace="pre-line";details.append(text);
      try { text.textContent=await load(); }
      catch (error) { text.remove(); summary.title=error.message; }
    };
  }
  async function select(id) {
    const pane=document.createElement("div");
    result.replaceChildren(pane);pane.textContent="正在读取原站资料…";
    try {
      const poi=await get("poi/"+id);
      pane.replaceChildren();
      const links=poi.exd?.find(item=>!item.view || item.view==="station")?.data?.connection || [];
      for (const line of links) if (/^[a-f0-9]{32}$/.test(line.eid)) row(pane,line.linename,async()=>{
        const {data}=await get("feature/"+line.eid);
        const diagram=(data.diagram || []).flatMap(([,n,km])=>{
          const label=n?.station || n?.poi || n?.info;return label ? [`${label}　${km ?? ""}`] : [];
        });
        return (diagram.length ? diagram : (data.stations || []).map(s=>`${s.name}　${s.mileage ?? ""}`)).join("\n");
      });
      const board=await get("stationroute/"+id);
      const note=document.createElement("p");note.textContent=`原站班表 ${board.update || ""} · ${board.list?.length || 0} 条`;pane.append(note);
      for (const train of board.list || []) {
        const label=`${train.opid}　${board.hash[train.from].name} → ${board.hash[train.to].name}　${train.arr || "—"} / ${train.dep || "—"}`;
        row(pane,label,async()=>{
          if (!/^CN\/[A-Z0-9]+$/.test(train.route)) return "原站未提供这趟列车的详情编号。";
          const data=await get("train/"+train.route.slice(3));
          function clock(code) {
            const m=/^([1-9])(\d\d)(\d\d)$/.exec(code);
            return m ? `${Number(m[1])>1 ? `+${Number(m[1])-1}日 ` : ""}${m[2]}:${m[3]}` : code || "—";
          }
          return (data.sections || []).flatMap(s=>s.stops.map(call=>`${call.name}　${clock(call.arr)} / ${clock(call.dep)}`)).join("\n");
        });
      }
    } catch(error) { pane.append(document.createTextNode(error.message)); }
  }
  start.onclick=async()=>{
    start.disabled=true;
    try {
      const query=StationCatalog.resolve(name,StationPanel.national);
      const choices=(await get("search?keyword="+encodeURIComponent(query))).filter(c=>/^geo\/[a-f0-9]{32}$/.test(c.query));
      const exact=choices.filter(c=>c.name===query);
      if (exact.length===1) await select(exact[0].query.slice(4));
      else {
        result.textContent=choices.length ? "选择原站记录　" : "原站未收录这个站名。";
        for (const choice of choices) { const b=document.createElement("button");b.textContent=choice.name;b.onclick=()=>select(choice.query.slice(4));result.append(b); }
      }
    } catch(error) { result.textContent=error.message; }
    finally { start.disabled=false; }
  };
}

// A station selection owns its requests. Network reads only start on expansion.
const StationOperations = (() => {
  let current, catalog,localPanel;
  function cancelPanel(){
    current?.abort();localPanel?.abort();localPanel=null;
  }

  const usURL=()=>new URL("./station-directory/local-amtrak.json",document.baseURI).href;
  async function readUS(){
    try{
      const cache=await caches.open("railway-atlas-personal-amtrak-v1");
      const file=await cache.match(usURL());if(!file)return null;
      const value=await file.json();return value?.provider==="us"&&value.stations?.NYP?value:null;
    }catch{return null}
  }
  async function restoreStations(){
    try{
      const hit=await (await caches.open("railway-atlas-personal-amtrak-v1")).match(usURL()+".index");
      if(hit)useLocalStations(await hit.json());
    }catch{}
  }
  async function saveUS(value){
    const pins=AmtrakFeed.index(value);
    useLocalStations(pins);
    try{const cache=await caches.open("railway-atlas-personal-amtrak-v1");
      await cache.put(usURL(),new Response(JSON.stringify(value),{headers:{"Content-Type":"application/json"}}));
      await cache.put(usURL()+".index",new Response(JSON.stringify(pins),{headers:{"Content-Type":"application/json"}}));return true;
    }catch{return false}
  }
  let usRefresh=false;
  const planData=new Map(),cachedBoards=new Map(),dbRequests=[];
  const localBoards=new Map();
  function hostedBoard(p,key){
    const boards=globalThis.atlasStationHints?.boards;
    if(!boards||!["nl","fr"].includes(key)||!p.pid?.startsWith(key+":"))return "";
    const y=Math.round(p.lat*1e7),x=Math.round(p.lon*1e7);
    for(let scale=2;scale<=16;scale*=2){
      const name=[key,scale,Math.floor(y*scale/1e7),Math.floor(x*scale/1e7)].join("_");
      if(/^[0-9a-f]{16}$/.test(boards[name]))return "./station-directory/boards/"+name+"-"+boards[name]+".json";
    }
    return "";
  }
  async function stationPlan(p,key,signal){
    const file=hostedBoard(p,key);
    if(file&&!planData.has(key)){
      const url="./station-directory/major/"+key+".json";
      // A previous full download is also usable offline, including after a shell update.
      if(!localBoards.has(file)&&navigator.serviceWorker?.controller){
        try{
          const summary=await caches.match(new URL(url,document.baseURI));
          if(summary?.ok&&!planData.has(key)){
            const data=await summary.json();
            const code=p.pid.slice(key.length+1);
            if(data?.provider===key&&data.index?.[code]&&data.stations?.[code]?.[4]===code&&Array.isArray(data.runs?.[0]?.[11])&&typeof data.runs[0][12]==="string"){
              planData.set(key,Promise.resolve(data));
            }
          }
        }catch{}
      }
      signal.throwIfAborted();
      if(!planData.has(key)){
        if(!localBoards.has(file)){
          if(localBoards.size>=5)localBoards.delete(localBoards.keys().next().value);
          localBoards.set(file,loadJSON(file,{priority:"high"}).catch(()=>{localBoards.delete(file);return null}));
        }
        const pack=await localBoards.get(file);
        const code=p.pid.slice(key.length+1);
        if(pack?.provider===key&&pack.index?.[code]&&pack.stations?.[code]?.[4]===code)return pack;
        signal.throwIfAborted();
      }
    }
    if(!planData.has(key)){
      planData.set(key,loadJSON("./station-directory/major/"+key+".json",{priority:"high"})
        .catch(error=>{planData.delete(key);throw error}));
    }
    return planData.get(key);
  }

  async function liveBoard(m,signal){
    const now=Date.now(),url=m.url,host=new URL(url).hostname;
    const hit=cachedBoards.get(url);
    if(hit&&now-hit.at<65000)return hit.data;
    if(AtlasPrefs.value.mode!=="online")throw Error("已切换到离线模式");
    signal.throwIfAborted();
    if((denied.get(host)||0)>now)throw Error("该来源暂时限制访问");
    if(m.kind==="de"){
      while(dbRequests.length&&now-dbRequests[0].time>61000)dbRequests.shift();
      if(dbRequests.length>=10||dbRequests.some(x=>x.url===url))throw Error("德国站牌每站每分钟查询一次");
      dbRequests.push({time:now,url});
    }
    const r=await fetch(url,{credentials:"omit",redirect:"error",cache:"no-store",signal:AbortSignal.any([signal,AbortSignal.timeout(m.kind==="nl"?85000:25000)])});
    if([403,429].includes(r.status))denied.set(host,Date.now()+1000*Math.max(r.status===403?900:60,Number(r.headers.get("Retry-After"))||0));
    if(!r.ok)throw Error("HTTP "+r.status);
    if(Number(r.headers.get("Content-Length"))>16000000)throw Error("响应过大");
    const data=["nl","fr"].includes(m.kind)?new Uint8Array(await r.arrayBuffer()):await r.text();
    if(data.length>16000000)throw Error("响应过大");
    if(cachedBoards.size>=8)cachedBoards.delete(cachedBoards.keys().next().value);
    cachedBoards.set(url,{data,at:Date.now()});
    return data;
  }
  function departureCard(r){
    const el=node("article","","departure-card");
    const date=r.when.match(/^(\d{4}-\d\d-\d\d) (\d\d:\d\d)$/);
    const left=node("div","","departure-time"),right=node("div","","departure-body");
    const clock=node("time",date?date[2]:r.when);
    clock.title=r.when;clock.setAttribute("aria-label",r.when);left.append(clock);
    let status=r.badge||r.status||r.detail.split(" · ")[0],tone="plan";
    if(/取消|停运|跳站|无此/.test(status))tone="cancel";
    else if(/早 |晚 |延误|未定/.test(r.detail))tone="late";
    else if(/预计|按时|已发/.test(status))tone="live";
    const badge=node("span",status,"departure-badge "+tone);
    const head=node("div","","departure-top");
    head.append(node("strong",r.service),badge);
    const details=r.note??r.detail.split(" · ").slice(1).join(" · ");
    right.append(head,node("div",r.to?"往 "+r.to:"目的地未标注","departure-destination"));
    const note=[r.operator,details].filter(Boolean).join(" · ");
    if(note) {
      const annotation=node("small",note,"departure-annotation");
      globalThis.OperatorMarks?.mark(annotation,r.operator);
      right.append(annotation);
    }
    el.append(left,right);return el;
  }
  async function majorPanel(p,signal,active,container,board,search){
    if(typeof MajorRail==="undefined")return;
    const api=MajorRail,key=api.region(p);
    if(!key)return;
    let job,offset=0,limit=8,filter="",data,context,pack,trail=[],loading=false;
    let journeySequence=0,journeyController=null;
    function cancelJourney(){
      journeySequence++;journeyController?.abort();journeyController=null;
    }
    signal.addEventListener("abort",cancelJourney,{once:true});
    const title=node("h4","本站发车与运行信息"),meta=node("div"),tools=node("div","","operations-tools"),
      output=node("div"),links=node("div"),searchText=node("input"),company=node("select"),dates=node("select");
    company.setAttribute("aria-label","班次运营商");
    dates.setAttribute("aria-label","车站当地日期");
    searchText.placeholder="车次或目的地";searchText.type="search";searchText.setAttribute("aria-label",searchText.placeholder);
    for(let i=-1;i<=7;i++)dates.add(new Option((["昨天","今天","明天"][i+1]||i+" 天后"),i));
    dates.value="0";dates.onchange=()=>{offset=Number(dates.value);load()};
    company.onchange=()=>{cancelJourney();filter=company.value;limit=8;paint()};
    searchText.oninput=()=>{cancelJourney();limit=8;paint()};
    tools.classList.add("departure-tools");tools.append(dates,company,searchText);
    title.className="departure-heading";title.textContent="发车";
    title.append(node("span",({de:"DBF",gb:"National Rail",us:"Amtrak",fr:"SNCF",nl:"OVapi",jr:"JR 东日本"})[api.area(p)]||""));
    let lastData,lastRelations=-1,lookup=[],operators=[];
    function paint(){
      if(!active()||!data)return;
      if(lastData!==data||lastRelations!==board.routes.length){
        api.stationLinks(p,data,board.routes);
        lastData=data;lastRelations=board.routes.length;
        operators=[...new Set(data.departures.map(r=>r.operator).filter(Boolean))];
        lookup=data.departures.map(r=>[r.service,r.to,r.operator,r.detail,r.description,r.when,r.line,...(r.via||[])].join(" ").toLocaleLowerCase());
      }
      const query=searchText.value.trim().toLocaleLowerCase();
      meta.replaceChildren();
      const date=data.departures[0]?.when?.match(/^\d{4}-\d\d-\d\d/)?.[0];
      const stateInfo=node("details","","departure-note");
      const fail=data.notes.some(t=>/未能|失败|过期|未取得/.test(t));
      const count=data.departures.filter(d=>d.status&&d.status!=="计划").length;
      const label=loading?"正在更新":fail?"更新受限":count?count+" 条运行信息":"时刻与来源";
      stateInfo.append(node("summary",label),...data.notes.map(t=>node("small",t)));
      stateInfo.classList.toggle("warn",fail);
      meta.className="departure-meta";
      meta.append(node("span",date?date+" · 当地时间":"按当地时间显示"),stateInfo);
      const ops=operators;
      company.replaceChildren(new Option("运营商",""),...ops.map(o=>new Option(o,o)));
      company.value=filter;company.hidden=ops.length<2;
      searchText.hidden=data.departures.length<2&&!trail.length&&data.options.length<4;
      dates.hidden=!pack.stations;
      const entries=(!filter&&!query)?data.departures:data.departures.filter((r,i)=>(!filter||r.operator===filter)&&lookup[i].includes(query));
      output.replaceChildren();links.replaceChildren();
      if(trail.length)meta.prepend(button("返回上一级",()=>{trail.pop();load()}));
      output.className="departure-list";
      if(data.departures.length)output.append(node("small",entries.length?entries.length+" 条发车记录":"没有匹配的车次，请调整筛选。","departure-count"));
      for(const r of entries.slice(0,limit)){
        const item=departureCard(r);
        if(r.via?.length){
          const path=node("details"),line=[r.origin,r.description].filter(Boolean).join(" · ");
          path.append(node("summary","经由及沿线站点"),node("small",line),node("small",r.via.join(" → ")));item.append(path);
        }
        if(r.relations?.length===1){
          const exact=board.routes.find(a=>a.id===r.relations[0]);
          if(exact)item.append(button("查看同编号、同方向的 OSM 线路",()=>openService(exact,p)));
        }
        if(r.shape&&pack.shapes?.[r.shape])item.append(button("查看 Amtrak 计划线路",()=>{
          LineFocus.set("计划线路 · "+r.service,[pack.shapes[r.shape]],[],{fittedLine:true,note:"Amtrak GTFS · "+r.when});
          LineFocus.fitSelection();
        }));
        if(["fr","nl","us"].includes(key)&&r.id&&r.day&&r.stop){
          const originNames={fr:"SNCF",nl:"荷兰铁路",us:"Amtrak"};
          const journeyButton=button("从本站开始沿线旅行",async()=>{
            const token=++journeySequence;
            journeyController?.abort();
            journeyController=new AbortController();
            const travelSignal=AbortSignal.any([signal,journeyController.signal]);
            journeyButton.disabled=true;journeyButton.textContent="正在匹配沿线轨道…";
            try{
              travelSignal.throwIfAborted();
              const run=api.journey(pack,r.id,r.day,r.stop,r.index),first=run.boarding,
                boarded=run.stops.slice(first),offset=Math.floor((boarded[0].departure??boarded[0].arrival??0)/1440),
                stops=boarded.map((s,i)=>({name:s.station,arrival:i===0?null:s.arrival==null?null:s.arrival-offset*1440,
                  departure:i===boarded.length-1?null:s.departure==null?null:s.departure-offset*1440,coordinate:s.coordinate}));
              const departure=stops[0].departure;
              if(!Number.isInteger(departure)||stops.length<2)throw Error("本站没有完整的后续停站时刻。");
              let geometry=null,source="",sourceURL="";
              if(key==="us"&&r.shape&&pack.shapes?.[r.shape]){
                const points=pack.shapes[r.shape].map(p=>Array.isArray(p)&&p.length>=2?[p[0],p[1]]:null);
                if(points.some(p=>!p||!p.every(Number.isFinite)))throw Error("Amtrak 计划轨迹含无效坐标。");
                geometry=api.matchedRoute({parts:[points]},stops);
                source=`${originNames[key]} GTFS shape ${r.shape}`;
                sourceURL="https://content.amtrak.com/content/gtfs/GTFS.zip";
              }else{
                if(typeof RouteProfile==="undefined")throw Error("地图线路匹配器尚未载入。");
                const normalize=value=>String(value||"").toLocaleLowerCase().normalize("NFKD").replace(/\p{M}/gu,"")
                  .replace(/[^\p{L}\p{N}]/gu,"");
                const wanted=normalize(r.to),related=new Set(r.relations||[]),
                  candidates=board.routes.filter(candidate=>
                    (candidate.mode??candidate.tags?.route)==="train"&&/^relation\/[1-9]\d*$/.test(candidate.id)&&
                    (!related.size||related.has(candidate.id)));
                candidates.sort((a,b)=>{
                  const to=value=>normalize(value.to??value.tags?.to??"");
                  return Number(to(b)===wanted)-Number(to(a)===wanted);
                });
                const directed=candidates.filter(c=>wanted&&normalize(c.to??c.tags?.to)===wanted);
                const choices=directed.length?directed:candidates;
                let lastError="",matches=[];
                for(const candidate of choices.slice(0,6)){
                  try{
                    travelSignal.throwIfAborted();
                    const profile=await RouteProfile.journeyProfile(candidate,travelSignal);
                    const parts=(profile.parts||[]).map(part=>part.map(([lon,lat])=>[lat,lon]));
                    const match=api.matchedRoute({parts,positions:profile.positions},stops);
                    if(match&&!matches.some(row=>api.sameTrack(row.match,match)))matches.push({candidate,match});
                  }catch(error){
                    if(travelSignal.aborted)throw error;
                    if(error.name==="AbortError"||error.name==="TimeoutError")throw Error("线路查询超时，请重试。");
                    lastError=error.message;
                  }
                }
                matches.sort((a,b)=>a.match.score-b.match.score);
                if(matches.length>1&&matches[1].match.score-matches[0].match.score<30)
                  throw Error("已找到多个同样接近的列车线路，无法唯一确定实际径路，未启动。");
                if(matches[0]) {
                  geometry=matches[0].match;
                  source="OSM 轨道成员 · "+matches[0].candidate.name;
                  sourceURL=`https://www.openstreetmap.org/${matches[0].candidate.id}`;
                }
                if(!geometry)throw Error(choices.length
                  ? `已找到${originNames[key]}全程时刻，但候选 OSM 线路没有按站序匹配成连续轨迹${lastError?" · "+lastError:""}。未开始播放。`
                  : `已找到${originNames[key]}全程时刻，但本站没有可核对的 OSM 列车线路。未开始播放。`);
              }
              travelSignal.throwIfAborted();
              if(token!==journeySequence||!active()||!data.departures.some(x=>x.id===r.id&&x.stop===r.stop&&x.day===r.day&&x.index===r.index))throw new DOMException("旧的列车选择已取消","AbortError");
              if(!geometry||geometry.legs.length!==stops.length-1)throw Error("全程线路不完整或未能连续匹配，未开始播放。");
              const dateOffset=StationCatalog.day(run.serviceDate,offset),
                route={id:`${run.id}/section/${first}-${run.stops.length-1}`,train:run.train,serviceDate:dateOffset,
                  stops:stops.map(s=>({...s,arrival:s.arrival,departure:s.departure})),legs:geometry.legs,
                  stopCoordinates:geometry.matchedStops,geometryAvailable:true,
                  geometryKinds:geometry.legs.map(()=>3),timeZone:run.timeZone,
                  source:{title:source,url:sourceURL,note:`${originNames[key]} ${run.version} · GTFS 运营时区 ${run.timeZone}。按上车区间和停站顺序匹配计划轨迹，仅供模拟。`}};
              displayTimetableJourney(route);
              startPlayback();
            }catch(error){if(!travelSignal.aborted&&active())showToast(error.message||"无法匹配这趟列车的连续线路。");}
            finally{journeyButton.disabled=false;journeyButton.textContent="从本站开始沿线旅行";if(token===journeySequence)journeyController=null;}
          });
          item.append(journeyButton);
          if(key==="us")item.append(node("small","播放按美东运营时区，站牌按车站当地时间。"));
        }
        if(r.points&&r.stops){
          const calls=node("div","","route-profile-stops");
          r.stops.forEach((name,i)=>calls.append(button(name,()=>{
            const ll=L.latLng(r.points[i]);state.map.setView(ll,15,{animate:false});
            RailMapLayers.inspect(name,{railway:"station","atlas:source":key},true,ll);
          })));
          item.querySelector("details")?.append(calls);
        }
        output.append(item);
      }
      const next=data.options.filter(o=>!o.external&&/\/tt\d+\/|\/train\/\d+\//.test(o.url)&&o.name.toLowerCase().includes(query));
      for(const o of data.options.filter(o=>o.external||!(/\/tt\d+\/|\/train\/\d+\//.test(o.url))))links.append(link(o.name,o.url));
      for(const o of next.slice(0,limit))links.append(button(o.name,()=>{trail.push({...o,line:trail[0]?.name.split(" · ")[0]});load()}));
      if(key==="us")links.append(button("更新本机 Amtrak 时刻表",()=>{
        cancelJourney();planData.delete(key);usRefresh=true;majorPanel(p,signal,active,container,board,search);
      }));
      if(entries.length>limit||next.length>limit)links.append(button("再显示 20 条",()=>{limit+=20;paint()}));
    }
    container.addEventListener("relations",paint);
    async function load(){
      cancelJourney();job?.abort();job=new AbortController();const local=job.signal;
      const now=Date.now();
      limit=8;filter="";searchText.value="";
      context=api.planFor(p,pack,now,offset);
      if(!context){
        if(key==="us")container.textContent="未能唯一匹配 Amtrak 车站。请用站码或原站名搜索。";
        else container.replaceChildren();
        return;
      }
      container.replaceChildren(title,meta,tools,output,links);
      const chosen=trail.at(-1);
      data=api.page(null,context,pack,now,offset);
      loading=!offset&&AtlasPrefs.value.mode==="online";
      if(!loading){paint();return}
      paint();
      try{
        const raw=await liveBoard(chosen?{...context,url:chosen.url}:context,AbortSignal.any([signal,local]));
        if(local.aborted||!active()||AtlasPrefs.value.mode!=="online")return;
        data=api.parseBoard(context,pack,raw,Date.now(),offset,chosen);
        api.stationLinks(p,data,board.routes);
      }catch(e){
        if(local.aborted||!active())return;
        data.notes.push("暂未取得当日更新 · "+(e.name==="TypeError"?"浏览器无法直接读取，请打开来源页或使用 Mac 版。":e.message));
      }finally{if(!local.aborted){loading=false;paint()}}
    }
    try{
      if(key==="us"&&!planData.has(key)){
        const saved=usRefresh?null:await readUS();usRefresh=false;
        if(!active())return;
        if(saved)planData.set(key,Promise.resolve(saved));
        else{
          container.replaceChildren(node("h4","Amtrak · 本机时刻表"));
          const helper=node("small","从 Amtrak 官网下载 GTFS.zip，选取后即可在本机查日期和计划线路。");
          const file=node("input");file.type="file";file.accept=".zip,application/zip";
          file.setAttribute("aria-label","选取 Amtrak GTFS.zip");
          file.onchange=async()=>{
            const selected=file.files[0];if(!selected)return;
            const worker=new Worker("./station-directory/major/import-worker.js");
            try{
              if(selected.size>64*1024*1024)throw Error("文件超过 64 MB");
              helper.textContent="正在核验车次、站序和轨迹…";file.disabled=true;
              const parsed=await new Promise((resolve,reject)=>{
                worker.onmessage=e=>e.data.error?reject(Error(e.data.error)):resolve(e.data.data);
                worker.onerror=()=>reject(Error("时刻表读取失败"));
                worker.postMessage(selected);
              });
              if(!active())return;
              planData.set(key,Promise.resolve(parsed));
              const stored=await saveUS(parsed);
              pack=parsed;await load();
              if(!stored)container.append(node("small","空间不足，仅保留至本次页面关闭。"));
            }catch(e){helper.textContent=e.message}finally{worker.terminate();file.disabled=false}
          };
          container.append(helper,link("Amtrak 官方 GTFS.zip","https://content.amtrak.com/content/gtfs/GTFS.zip"),file);
          return;
        }
      }
      pack=await stationPlan(p,key,signal);
      if(!active())return;
      if(api.area(p)==="jr"){
        const extra=node("section","","major-board");
        container.before(extra);
        const aux=api.extra(p,pack),ad=api.advisory(p);
        if(!aux&&!ad)extra.remove();
        else {
          const show=out=>{
            extra.replaceChildren(node("h4","新干线与地区公告"));
            for(const note of out.notes)extra.append(node("small",note));
            if(out.departures.length){
              const input=node("input");input.placeholder="筛选新干线车次或目的地";input.setAttribute("aria-label",input.placeholder);
              const list=node("div");let limit=6;
              const draw=()=>{
                const filtered=out.departures.filter(r=>[r.service,r.to,r.detail].join(" ").includes(input.value.trim()));
                list.replaceChildren(node("small","匹配 "+filtered.length+" 条"));
                for(const r of filtered.slice(0,limit)){
                  const part=departureCard(r);
                  if(r.via?.length){const calls=node("details");calls.append(node("summary","经停"),node("small",r.via.join(" → ")));part.append(calls)}
                  list.append(part);
                }
                if(filtered.length>limit)list.append(button("再显示 20 条",()=>{limit+=20;draw()}));
              };
              input.oninput=()=>{limit=6;draw()};extra.append(input,list);draw();
            }
            for(const site of out.options)extra.append(link(site.name,site.url));
          };
          show(api.related(p,pack,Date.now(),null));
          if(aux&&AtlasPrefs.value.mode==="online")void Promise.allSettled(aux.urls.map(url=>liveBoard({...aux,url},signal))).then(values=>{
            if(!active())return;
            const raw=values.filter(v=>v.status==="fulfilled").map(v=>v.value);
            const r=api.related(p,pack,Date.now(),raw.length?raw:null);
            if(raw.length<values.length)r.notes.push("部分方向未返回，浏览器可打开来源页查询。");
            show(r);
          }).catch(()=>{});
        }
      }
      await load();
    }catch(e){if(active())container.textContent="本站补充资料暂不可用。"}
  }
  function openService(r,p){
    RailMapLayers.inspect(r.name,{railway:"rail"},false,L.latLng(p.lat,p.lon),
      {routeChoices:[{id:r.id,name:r.name,tags:{route:r.mode,operator:r.operator,network:r.network,ref:r.ref,from:r.from,to:r.to,"atlas:routeSource":"OSM · QLever"}}],openService:true});
  }


  const denied=new Map();
  const node=(tag,text,cls)=>Object.assign(document.createElement(tag),{textContent:text||"",className:cls||""});
  const button=(text,action)=>Object.assign(node("button",text),{type:"button",onclick:action});
  const link=(title,url)=>Object.assign(node("a",title),{href:url,target:"_blank",rel:"noopener noreferrer"});
  async function fetchData(url,signal){
    const host=new URL(url).hostname;
    if((denied.get(host)||0)>Date.now())throw Error("数据源暂时限制请求");
    if(AtlasPrefs.value.mode!=="online")throw Error("已切换到离线模式");
    const r=await fetch(url,{signal:AbortSignal.any([signal,AbortSignal.timeout(18000)]),redirect:"error",credentials:"omit",headers:{Accept:host==="qlever.dev"?"application/sparql-results+json":"application/json"}});
    if(r.status===429||r.status===403)denied.set(host,Date.now()+1000*Math.max(r.status===403?900:60,Number(r.headers.get("Retry-After"))||0));
    if(!r.ok)throw Error(host+" · HTTP "+r.status);
    if(Number(r.headers.get("Content-Length"))>3000000)throw Error("运营信息过大");
    const text=await r.text();if(text.length>3000000)throw Error("运营信息过大");
    return JSON.parse(text);
  }
  function mount(parent,name,coords,tags={},id=""){
    cancelPanel();
    const pair=pointToLatLng(coords);
    if(!pair)return;
    const station={name,lat:pair[0],lon:pair[1],alias:[tags.name,tags["name:en"],tags["name:zh"],tags.local_name].filter(Boolean),
      sample:{train:tags["atlas:sampleTrain"]||"",date:tags["atlas:sampleDate"]||""},
      pid:tags["atlas:providerID"]||"",op:tags.operator||"",mode:tags.station||tags.railway||"",uic:tags.uic_ref||"",id:tags["atlas:osm"]||id};
    const root=node("details","","station-operations"),heading=node("summary","本站线路、运营商和发车");
    const body=node("div","","operations-body");
    root.append(heading,body);parent.prepend(root);
    async function start(p){
      cancelPanel();
      const task=current=new AbortController(),signal=task.signal;
      const active=()=>!signal.aborted&&root.isConnected&&root.open&&!$("infoPanel").hidden;
      const op=RailOperations;
      const board=op.local(p,{catalog:[],jp:[]});
      const tasks=AtlasPrefs.value.mode==="online"?op.tasks(p):[];
      let base={catalog:[],jp:[]},catalogLoading=true;
      let loading=tasks.length,operator="",query="",limit=10;
      const status=node("small"),summary=node("div"),output=node("div"),list=node("div"),filter=node("select"),search=node("input"),sources=node("details");
      filter.setAttribute("aria-label","选择运营商");search.type="search";search.placeholder="线路、车次、运营商或目的地";search.setAttribute("aria-label",search.placeholder);
      const tools=node("div","","operations-tools");tools.append(filter,search);
      const refresh=button("刷新",()=>start(p));
      const major=node("section","","major-board");
      body.replaceChildren(summary,major,status,tools,output,list,sources,refresh);
      if(globalThis.MajorRail?.region(p))major.append(node("small","正在读取本站时刻…"));
      if(CorridorBoard.relevant(p)){
        // The scheduled, locally playable board remains interactive when the
        // network layer is shut down. Closing the station cancels both.
        const section=localPanel=new AbortController();
        const visible=()=>!section.signal.aborted&&root.isConnected&&root.open&&!$("infoPanel").hidden;
        void CorridorBoard.mount(p,major,section.signal,visible,departureCard);
      }
      else void majorPanel(p,signal,active,major,board,search);
      if(p!==station)body.prepend(button("返回原车站",()=>start(station)));
      function render(){
        if(!active())return;
        summary.replaceChildren();
        if(board.identity!==$("infoTitle").textContent)summary.append(node("strong",board.identity));
        if(board.agency){
          const manager=node("small","车站管理方 · "+board.agency);
          globalThis.OperatorMarks?.mark(manager,board.agency);
          summary.append(manager);
        }
        status.textContent=(loading||catalogLoading?"正在补充资料… · ":"")+board.routes.length+" 条站区线路关系 · "+(board.departures.length?board.departures.length+" 条其他发车记录":"地图资料");
        const all=[...board.routes,...board.departures];
        const ops=[...new Set(all.map(r=>r.operator).filter(Boolean))].sort();
        filter.replaceChildren(new Option("全部运营商",""),...ops.map(o=>new Option(o,o)));
        filter.value=operator;filter.hidden=!ops.length;tools.hidden=!all.length;
        const matches=r=>(!operator||r.operator===operator)&&[r.name,r.service,r.ref,r.operator,r.to,r.from,r.network,r.via].join(" ").toLowerCase().includes(query);
        output.replaceChildren();list.replaceChildren();
        for(const c of board.candidates||[])output.append(button(c.name+" · "+c.mode+" · "+c.d+" m · "+c.id,()=>start({...c,alias:c.alias})));
        if(board.candidates?.length)output.prepend(node("small","请选择要查询的站点，以下为附近候选。"));
        const departures=board.departures.filter(matches);
        if(departures.length)output.append(node("h4","近期发车 · 车站当地时间"));
        for(const d of departures.slice(0,limit)){
          const item=node("article");
          item.append(node("b",d.when+" · "+d.service),node("div",[d.operator,d.to&&"往 "+d.to].filter(Boolean).join(" · ")),node("small",d.detail));
          globalThis.OperatorMarks?.mark(item.children[1],d.operator);
          output.append(item);
        }
        const lines=board.routes.filter(matches);
        if(lines.length)list.append(node("h4","本站及同站区 · OSM 线路"));
        for(const r of lines.slice(0,limit)){
          const item=node("article");
          const sub=[r.operator||"运营商未标注",r.network!==r.operator?r.network:"",r.period,r.interval&&"标注间隔 "+r.interval].filter(Boolean);
          item.append(button(r.name,()=>RailMapLayers.inspect(r.name,{railway:"rail"},false,L.latLng(p.lat,p.lon),
            {routeChoices:[{id:r.id,name:r.name,tags:{route:r.mode,operator:r.operator,network:r.network,ref:r.ref,from:r.from,to:r.to,"atlas:routeSource":"OSM · QLever"}}],openService:true})),node("small",sub.join(" · ")));
          globalThis.OperatorMarks?.mark(item.lastElementChild,r.operator || r.network);
          list.append(item);
        }
        if(lines.length>limit||departures.length>limit)list.append(button("显示更多",()=>{limit+=25;render()}));
        if(!catalogLoading&&!loading&&!all.length)list.append(node("p","暂无其他线路记录。资料缺失不表示停运。"));
        if(!loading&&all.length&&!departures.length&&!lines.length)list.append(node("small","没有匹配项，请调整筛选。"));
        list.append(node("small","线路关系不能确认今天开行。时刻以运营商公告为准。"));
        for(const note of new Set(board.notes))list.append(node("small",note));
        for(const site of board.options)list.append(link(site.name,site.url));
        const candidates=op.local({...p,operators:ops},{catalog:base.catalog,jp:[]}).sources;
        sources.hidden=catalogLoading||!base.date;
        sources.replaceChildren(node("summary","区域数据目录 · "+candidates.length));
        sources.append(node("small","按覆盖框列出候选，可能包含公交或其他系统，须核对是否服务本站。"));
        for(const row of candidates)sources.append(node("small",row.code+" · "+row.name+" · "+row.kind+" · "+row.id));
        sources.append(link("查询 Mobility Database","https://mobilitydatabase.org/"));
        sources.append(node("small","Mobility Database · CC0 · "+base.date));
      }
      search.oninput=()=>{query=search.value.trim().toLowerCase();limit=10;render()};
      filter.onchange=()=>{operator=filter.value;limit=10;render()};
      render();
      // A slow regional directory must not block the station plan or route lookup.
      catalog??=loadJSON("./station-directory/operations.json").catch(e=>{catalog=null;throw e});
      void catalog.then(value=>{
        if(!active())return;
        const saved=op.local(p,value);
        base=value;
        board.departures.unshift(...saved.departures);
        board.notes.unshift(...saved.notes);
        board.options.unshift(...saved.options);
      }).catch(()=>{if(active())board.notes.push("区域资料未能读取，可刷新重试。")})
        .finally(()=>{catalogLoading=false;render()});
      if(!loading){board.notes.push("离线模式 · 仅显示本地资料");render()}
      await Promise.all(tasks.map(async kind=>{
        let q={...p};
        try{
          for(let n=0;kind&&n<3;n++){
            if(!active())return;
            const url=op.next(q,kind);if(!url)break;
            const r=op.parse(q,kind,await fetchData(url,signal));
            if(!active()||AtlasPrefs.value.mode!=="online")return;
            if(r.match){q={...q,...r.match};board.identity=q.name;board.agency=q.op;}
            if(r.code)q.code=r.code;
            board.notes.push(...r.notes);board.routes.push(...r.routes);if(r.routes.length)major.dispatchEvent(new Event("relations"));board.departures.push(...r.departures);
            if(r.candidates.length)board.candidates=r.candidates;
            kind=r.next;
          }
        }catch(e){if(active())board.notes.push((kind==="station"||kind==="services"?"线路关系":"发车资料")+"未能读取 · "+e.message);}
        finally{loading--;render()}
      }));
    }
    root.ontoggle=()=>{if(root.open)start(station);else if(root.isConnected)cancelPanel()};
  }
  return {mount,restoreStations,cancel:cancelPanel,stopOnline:()=>current?.abort()};
})();
