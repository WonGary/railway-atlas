// A separate foreground pane keeps the original map layers interactive and lets
// tile arrivals, zooms and preference changes retain their normal paint styles.
const LineFocus = (() => {
  let map, ink, current, rimRenderer, trackRenderer, renderer;
  let frame, fitting = false, layoutTick = 0, directoryRings=[];
  const floatingUI="#mapLegend,#mapStatus,#uiShelf,#basemapCreditLine,#lineFocusBar,#footprintBar,.map-notices,#map .leaflet-control";
  const files = new Map(), noticeAfter = 5000;
  async function file(path,signal) {
    if (files.has(path)) return files.get(path);
    const overview=/^overviews\/(?:index|\d{2})\.json$/.test(path);
    for(let attempt=0;;attempt++){
      let transient=true;
      try{
        const response=await fetch("./station-directory/"+path,{signal,cache:attempt?"reload":"default"});
        if(!response.ok){
          transient=[408,500,502,503,504].includes(response.status) && !response.headers.has("Retry-After");
          throw Error(`HTTP ${response.status}`);
        }
        const data=await response.json();
        if(signal.aborted)throw Error("selection changed");
        if (files.size>=48) files.delete(files.keys().next().value);
        files.set(path,data);
        return data;
      }catch(error){
        if(signal.aborted || !overview || attempt || !transient)throw error;
      }
    }
  }
  function cancelPending() {
    if (!current) return;
    clearTimeout(current.timer); current.controller?.abort();
  }
  function stationSheet(mode) {
    const panel=$("infoPanel"), button=$("lineStationSheet");
    if (!mode || panel.hidden || !matchMedia("(max-width:520px)").matches) {
      delete panel.dataset.lineSheet; button.setAttribute("aria-expanded","true"); return;
    }
    const transfer=mode==="compact" && $("infoContent").contains(document.activeElement);
    panel.dataset.lineSheet=mode;
    const expanded=mode==="expanded";
    button.setAttribute("aria-expanded",String(expanded));
    button.textContent=expanded?"收起资料":"展开资料";
    if (transfer) button.focus({preventScroll:true});
  }
  function setup(target) {
    map=target;
    const pane=map.createPane("lineFocus");
    pane.style.zIndex=620; pane.style.pointerEvents="none";
    // Keep casings below every track and station rings above arriving rail tiles.
    [rimRenderer,trackRenderer,renderer]=Array.from({length:3},()=>L.svg({pane:"lineFocus",padding:.4}).addTo(map));
    ink=L.layerGroup().addTo(map);
    map.on("zoomend",sizeDirectoryRings);
    $("clearLineFocus").onclick=()=>clear();
    $("lineStationSheet").onclick=()=>stationSheet($("infoPanel").dataset.lineSheet==="compact"?"expanded":"compact");
    matchMedia("(max-width:520px)").addEventListener("change",e=>{
      stationSheet(e.matches && current?.directory && current.fittedLine?"compact":null);
    });
    document.addEventListener("keydown",e=>{
      if (e.key==="Escape" && current && !e.target.closest?.("input,textarea,dialog,select")) clear();
    });
    // Keep a full-line camera through layout changes, until the user moves the map.
    map.on("movestart", () => {
      if (!fitting) {
        frame = null;
        if (current) current.cameraReleased = true;
      }
    });
    const schedule = () => {
      if (frame && !layoutTick) layoutTick = requestAnimationFrame(() => {
        layoutTick = 0;
        if (frame) applyFrame(frame);
      });
    };
    const panels = document.querySelectorAll(".app-shell > .left-rail,.app-shell > .right-panel,#mapTopbar,#playbackBar,.map-readouts,#map .leaflet-top,#map .leaflet-bottom,"+floatingUI);
    const sizes = new ResizeObserver(entries => {
      for (const {target} of entries) {
        if (target.id!=="lineFocusBar" && target.id!=="footprintBar") continue;
        const height=Math.ceil(target.getBoundingClientRect().height);
        if (height) target.parentElement.style.setProperty("--"+target.id+"-height",height+"px");
      }
      schedule();
    });
    for (const el of [map.getContainer(), ...panels]) sizes.observe(el);
    const visibility = new MutationObserver(schedule);
    for (const el of [document.querySelector(".app-shell"), ...panels])
      visibility.observe(el,{attributes:true,attributeFilter:["class","hidden","data-ui-folded","data-left-layout","data-right-layout"]});
    for (const el of panels) el.addEventListener("transitionend",schedule);
    $("mapLegendDetails").addEventListener("toggle",schedule);
  }
  function clear() {
    frame = null;
    if (!current) return;
    stationSheet(null);
    cancelPending();
    current=null; directoryRings=[]; ink.clearLayers();
    $("lineGapList").open=false;
    $("lineGapList").hidden=true;
    map.getContainer().classList.remove("line-focused","full-line-view");
    $("lineFocusBar").hidden=true;
    StationLabels.schedule();
  }
  const pathOptions={pane:"lineFocus",interactive:false,lineCap:"round",lineJoin:"round"};
  function tracks(paths,styles,layer=ink) {
      if (!paths.length) return;
      L.polyline(paths,{...pathOptions,renderer:rimRenderer,color:"#ffffff",weight:7.5,opacity:.9}).addTo(layer);
      const groups=new Map();
      paths.forEach((path,i)=>{
        const style=styles?.(i) || {}, color=style.color || AtlasPrefs.value.focusColor;
        const key=[color,style.dashArray || ""].join("|");
        if (!groups.has(key)) groups.set(key,{color,dashArray:style.dashArray,parts:[]});
        groups.get(key).parts.push(path);
      });
      for (const {color,dashArray,parts} of groups.values())
        L.polyline(parts,{...pathOptions,renderer:trackRenderer,color,dashArray,weight:4.4,opacity:1}).addTo(layer);
  }
  function drawExtra(entry) {
    const group=L.layerGroup();
    tracks(entry.samples.map(s=>s.path),i=>entry.samples[i].style(),group);
    ink.addLayer(group);
    if (entry.group) ink.removeLayer(entry.group);
    entry.group=group;
  }
  function addTracks(key, samples) {
    if (!current || !samples.length || current.extra.has(key)) return;
    const entry={samples};
    current.extra.set(key,entry);
    drawExtra(entry);
  }
  // Clip in the tile's pixel space. An ancestor keeps only the portions for
  // which no finer matching rail geometry has arrived.
  function clippedSamples(samples,cell,inside) {
    const origin=L.point(cell.x*256,cell.y*256);
    const bounds=L.bounds(origin,origin.add([256,256])), result=[];
    for (const sample of samples) {
      const path=sample.path.map(ll=>map.project(ll,cell.z));
      let part=[];
      function finish() {
        if (part.length>1) result.push({...sample,path:part.map(p=>map.unproject(p,cell.z))});
        part=[];
      }
      function append(a,b) {
        if (a.equals(b)) return;
        if (part.length && !part.at(-1).equals(a)) finish();
        if (!part.length) part.push(a);
        part.push(b);
      }
      for (let i=1;i<path.length;i++) {
        const a=path[i-1], b=path[i], cut=L.LineUtil.clipSegment(a,b,bounds);
        if (inside) { if (cut) append(...cut); else finish(); }
        else if (!cut) append(a,b);
        else { append(a,cut[0]);finish();append(cut[1],b); }
      }
      finish();
    }
    return result;
  }
  function addTile(cell,samples) {
    if (!current || !samples.length) return;
    const key=`tile/${cell.z}/${cell.x}/${cell.y}`;
    if (current.extra.has(key)) return;
    let visible=clippedSamples(samples,cell,true);
    if (!visible.length) return;
    const contains=(outer,inner)=>inner.z>outer.z &&
      Math.floor(inner.x/2**(inner.z-outer.z))===outer.x && Math.floor(inner.y/2**(inner.z-outer.z))===outer.y;
    for (const entry of current.extra.values()) {
      if (!entry.cell) continue;
      if (contains(entry.cell,cell)) {
        entry.samples=clippedSamples(entry.samples,cell,false);
        drawExtra(entry);
      } else if (contains(cell,entry.cell)) visible=clippedSamples(visible,entry.cell,false);
    }
    const entry={cell,samples:visible};
    current.extra.set(key,entry);
    drawExtra(entry);
  }
  function sizeDirectoryRings() {
    if(!directoryRings.length)return;
    const narrow=matchMedia("(max-width:520px)").matches;
    const loc=directoryRings.map(marker=>map.latLngToLayerPoint(marker.getLatLng()));
    directoryRings.forEach((marker,i)=>{
      const defaultRadius=marker.options.atlasHitRadius;
      const spacing=Math.min(i?loc[i].distanceTo(loc[i-1]):Infinity,
        i+1<loc.length?loc[i].distanceTo(loc[i+1]):Infinity);
      const radius=narrow?Math.min(defaultRadius,Math.max(2,(spacing-8)/2.5)):defaultRadius;
      const weight=radius<defaultRadius?Math.max(1,Math.min(2.5,radius/2)):2.5;
      if(marker.getRadius()!==radius)marker.setRadius(radius);
      if(marker.options.weight!==weight)marker.setStyle({weight});
    });
  }
  function paint() {
    directoryRings=[];
    ink.clearLayers();
    const {parts,stops,selectStop}=current;
    const options={...pathOptions,renderer};
    if (current.backing) tracks(current.backing,current.backingStyle);
    tracks(parts,current.directory ? current.backingStyle : current.styleForPart);
    for (const entry of current.extra.values()) drawExtra(entry);
    const drawn=new Map();
    if (AtlasPrefs.value.showsStations) for (const [name,p,id,source] of stops) {
      const colors=stopColors(source), radius=4.7*AtlasPrefs.value.stationRadiusMultiplier;
      const marker=L.circleMarker(p,{...options,interactive:!!selectStop,bubblingMouseEvents:false,
        atlasFocusName:name,radius,weight:2.5,color:colors[0],fillColor:"#fff",fillOpacity:1});
      const places=drawn.get(name) || [];
      if (places.some(other=>marker.getLatLng().distanceTo(other)<250)) continue;
      places.push(p); drawn.set(name,places);
      StationLabels.bind(marker,name,{id:id||name,minZoom:0,focused:true,open: selectStop && (()=>selectStop(name,id))});
      marker.addTo(ink);
      if(current.directory && current.fittedLine && colors.length===1){
        marker.options.atlasHitRadius=radius;
        directoryRings.push(marker);
      }
      if (colors.length>1) {
        const step=2*Math.PI*radius/colors.length;
        colors.forEach((color,i)=>L.circleMarker(p,{...options,radius,weight:2.5,color,fill:false,
          lineCap:"butt",dashArray:`${step} ${step*(colors.length-1)}`,dashOffset:-i*step}).addTo(ink));
      }
    }
    sizeDirectoryRings();
    $("lineFocusName").textContent=current.title;
    $("lineFocusNote").textContent=current.note || "";
    $("lineFocusBar").hidden=false;
    map.getContainer().classList.add("line-focused");
    StationLabels.schedule();
  }
  function set(title,parts,stops=[],opts={}) {
    if (!map) return;
    cancelPending();
    stationSheet(opts.fittedLine && opts.directory?"compact":null);
    $("lineGapList").open=false;
    $("lineGapList").hidden=true;
    frame = null;
    current={title,parts,stops,extra:new Map(),started:performance.now(),...opts};
    map.getContainer().classList.toggle("full-line-view",Boolean(opts.fittedLine));
    paint();
    if (current.match) RailMapLayers.collectFocus(current.match);
    if (current.match?.name && !current.directory) void complete(current,current.match.name);
    return current;
  }
  async function supplementFromTrains({title,names,line,serviceDay,pins,positions,covered,add,read,decode,metres,live,progress}) {
    const dir=globalThis.atlasRailDirectory, meta=globalThis.atlasPathManifest;
    if (!dir || !meta || dir.edition!==meta.edition) return;
    const day=(serviceDay||dir.edition).replaceAll("-",""), calendars=new Set(dir.calendars.flatMap((days,i)=>days.includes(day)?[i]:[]));
    if(!calendars.size) return;
    const mileage=new Map(line.map(([n,km])=>[n,km]));
    // Do not borrow a train's geometry for two stations sharing several physical lines.
    const memberships=new Map();
    for (const [t,list] of dir.lines) for (const [n] of list) if (positions.has(n)) {
      if (!memberships.has(n)) memberships.set(n,new Set());
      memberships.get(n).add(t);
    }
    const missing=new Map();
    names.slice(0,-1).forEach((a,i)=>{
      const b=names[i+1], ka=mileage.get(a), kb=mileage.get(b);
      if (covered.has(i) || positions.get(a)<0 || positions.get(b)<0 || !pins.has(a) || !pins.has(b) ||
          !Number.isFinite(ka) || !Number.isFinite(kb) || ka===kb) return;
      const common=[...(memberships.get(a)||[])].filter(t=>memberships.get(b)?.has(t));
      if (common.length===1 && common[0]===title) missing.set(i,Math.abs(kb-ka)*1000);
    });
    if (!missing.size) return;
    // Group only candidates with consecutive calls across the missing interval.
    const groups=new Map();
    for (const [number,calendar,calls,trip] of dir.trains) {
      if (!calendars.has(calendar)) continue;
      for (let j=0;j<calls.length-1;j++) {
        const a=positions.get(dir.names[calls[j][0]]), b=positions.get(dir.names[calls[j+1][0]]), i=Math.min(a,b);
        if (Math.abs(a-b)!==1 || !missing.has(i)) continue;
        for (const key of meta.aliases[number] || [number.replace(/\d+$/,v=>String(Math.floor(Number(v)/100)))]) {
          const path=meta.groups[key]; if (!path) continue;
          if (!groups.has(path)) groups.set(path,new Map());
          const entries=groups.get(path);
          if (!entries.has(trip)) entries.set(trip,[]);
          entries.get(trip).push({j,i,a,b});
        }
      }
    }
    const queue=groups.entries();
    async function worker() {
      for (const [path,trips] of queue) {
        if (!live() || !missing.size) return;
        if (![...trips.values()].some(list=>list.some(x=>missing.has(x.i)))) continue;
        const bucket=await read("paths/"+path);
        if (!live()) return;
        if (!bucket) continue;
        let changed=false;
        for (const rows of Object.values(bucket.trains)) for (const row of rows) {
          if (!calendars.has(row.c)) continue;
          for (const {j,i,a,b} of trips.get(row.id) || []) {
            if (!missing.has(i) || dir.names[row.s[j]?.[0]]!==names[a] || dir.names[row.s[j+1]?.[0]]!==names[b]) continue;
            const points=decode(bucket.paths[row.p[j]]), km=missing.get(i);
            if (points.length<2 || metres(points[0],pins.get(names[a]))>1400 || metres(points.at(-1),pins.get(names[b]))>1400) continue;
            let length=0, step=0;
            for(let k=1;k<points.length;k++) { const d=metres(points[k-1],points[k]); length+=d; step=Math.max(step,d); }
            if (!length || step>32000 || Math.abs(length-km)>Math.max(2500,km*.18)) continue;
            if(add(i,i+1,a<b?points:points.reverse())) { missing.delete(i); changed=true; }
          }
        }
        if(changed && live()) progress();
      }
    }
    await Promise.all([worker(),worker()]);
  }
  async function complete(selection,name,requested=null) {
    const ctrl=new AbortController();
    selection.controller=ctrl;
    const live=()=>selection===current && !ctrl.signal.aborted;
    selection.timer=setTimeout(()=>{
      if (!live() || selection.overview?.state==="complete") return;
      selection.slow=true;
      const progress=selection.overview;
      selection.note="仍在后台补全全线"+(Number.isInteger(progress?.sections)
        ? ` · ${progress.stations}/${progress.totalStations} 个站所，${progress.sections}/${progress.totalSections} 个区间` : "，已找到的站所和轨迹可继续查看");
      $("lineFocusNote").textContent=selection.note;
    },Math.max(0,selection.started+noticeAfter-performance.now()));
    let failed=false;
    const read=async path=>{
      try { return await file(path,ctrl.signal); }
      catch (e) { if (!live()) throw e; failed=true; return null; }
    };
    const group=async (dir,title)=>{
      const index=await read(dir+"/index.json");
      const path=(index?.files || index)?.[title];
      return typeof path==="string" ? (await read(dir+"/"+path))?.[title] : null;
    };
    function note(text) {
      if (!live()) return;
      selection.note=text;
      $("lineFocusNote").textContent=text;
    }
    try {
      if (!requested && !JourneyKeepsakes.publicLine(name) && globalThis.CNRailMapBridge &&
          await CNRailMapBridge.fill(selection,name,live,paint,fitSelection)) return;
      const idx=await read("overviews/index.json");
      if (!live()) return;
      const title=idx?.aliases?.[name] || name, path=idx?.schema===1 && idx.files?.[title];
      const source=path ? (await read("overviews/"+path))?.[title] : null;
      if (!live()) return;
      if (selection.directory && idx?.styles?.[title]) {
        const profile=idx.styles[title];
        selection.match={name:profile.track};
        selection.backingStyle=()=>({color:AtlasPrefs.categories[AtlasPrefs.classify({railway:"rail",maxspeed:String(profile.speed)}).category][1]});
        RailMapLayers.collectFocus(selection.match);
      }
      const line=JourneyKeepsakes.publicLine(title);
      if (!selection.directory && line && !state.selectedStation && state.selectedMapFeature?.name===selection.title) {
        const section=document.createElement("section"), heading=document.createElement("strong");
        heading.textContent=`${title} · ${line.length} 个站所`;
        section.append(heading,JourneyKeepsakes.stationSequence(line));
        $("infoContent").prepend(section);
        selection.selectStop=n=>selectStation(n,{pan:false});
      }
      const wanted=requested || source?.names || line?.map(row=>row[0]);
      if (!wanted?.length) { selection.overview={state:"unavailable"}; note("没有找到可核对的全线资料，已保留当前轨迹"); return; }
      const agrees=(a,b)=>a?.length===b?.length && (a.every((s,i)=>s===b[i]) || a.every((s,i)=>s===b[b.length-1-i]));
      const same=source && agrees(wanted,source.names), names=same ? source.names : wanted;
      const total=names.length-1, parts=[], covered=new Set(), joins=new Set(), declaredGaps=new Set();
      const rawSlots=same ? source.pins.map(p=>p && [...p]) : [];
      const lookupPaths=new Map((same ? source.lookupMissing || [] : []).map(i=>[i,[]]));
      const ends=names.map(()=>[[],[]]);
      const positions=new Map();
      names.forEach((n,i)=>positions.set(n,positions.has(n)?-1:i)); // repeated station names require occurrence indices
      const valid=p=>Array.isArray(p) && p.length===2 && p.every(Number.isFinite) && Math.abs(p[0])<=85 && Math.abs(p[1])<=180;
      const metres=(a,b)=>111195*Math.hypot(a[0]-b[0],(a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));
      const decode=s=>{try { return typeof s==="string" ? RailPaths.decode(s) : []; } catch { return []; }};
      function add(a,b,shape,packed=false) {
        if (!(Number.isInteger(a)&&Number.isInteger(b)&&a>=0&&a<b&&b<names.length&&shape.length>=2)) return false;
        if (!packed && !Array.from({length:b-a},(_,k)=>a+k).some(i=>!covered.has(i))) return false;
        for(let i=a;i<b;i++) covered.add(i);
        for(const [i,paths] of lookupPaths) if(a<i && i<b) paths.push(shape);
        ends[a][1].push(shape[0]); ends[b][0].push(shape.at(-1)); parts.push(shape); return true;
      }
      const initial=new Map(selection.stops.filter(s=>valid(s[1])).map(s=>[s[0],s]));
      let stops=[];
      if (same) {
        stops=source.pins.flatMap((p,i)=>valid(p)?[[names[i],p]]:[]);
        selection.stationSources=source.stationSources || {};
        for (const [a,b,s] of source.edges) add(a,b,decode(s),true);
        for (const i of source.gaps || []) declaredGaps.add(i);
        for (const [i,s] of source.joins || []) {
          const path=decode(s);
          if(path.length>=2) { joins.add(i); parts.push(path); }
          else declaredGaps.add(i);
        }
      } else stops=names.flatMap(n=>{
        const pin=initial.get(n) || [n,StationMapBoard.coordinate(n)];
        return valid(pin[1]) ? [pin] : [];
      });
      const pins=new Map(stops.map(([n,p])=>[n,p]));
      function publish(searching=false) {
        if (!live()) return false;
        const gaps=new Set(declaredGaps);
        ends.forEach(([l,r],i)=>{
          if (!joins.has(i) && l.length && r.length && !l.some(a=>r.some(b=>metres(a,b)<=120))) gaps.add(i);
        });
        const done=total>0 && covered.size===total && stops.length===names.length && !gaps.size;
        if (parts.length) {
          if (selection.directory) selection.parts=parts;
          else selection.backing=parts;
        }
        selection.stops=stops;
        const missingStations=same && stops.length<names.length ? names.filter((_,i)=>!valid(rawSlots[i])) : [];
        const pendingSections=names.slice(0,-1).flatMap((from,i)=>covered.has(i)?[]:[`${from}—${names[i+1]}`]);
        const detail=$("lineGapList");
        detail.hidden=searching || !pendingSections.length;
        if(detail.hidden)detail.open=false;
        else{
          detail.querySelector("summary").textContent=`待查区间（${pendingSections.length}）`;
          const list=detail.querySelector("ul");
          list.replaceChildren(...pendingSections.map(label=>{
            const item=document.createElement("li");item.textContent=label;return item;
          }));
        }
        selection.overview={state:done?"complete":searching?"searching":"partial",stations:stops.length,missingStations,
          totalStations:names.length,sections:covered.size,totalSections:total,joinGaps:gaps.size,retryable:failed&&!done};
        if (done) clearTimeout(selection.timer);
        selection.note=`${done?"全线已补全":searching?(selection.slow?"仍在后台补全全线":"正在补全"):"部分覆盖"} · ${stops.length}/${names.length} 个站所，${covered.size}/${total} 个区间`
          +(gaps.size?`，${gaps.size} 处站内未接续`:"")
          +(missingStations.length?`；待定位：${missingStations.slice(0,3).join("、")}${missingStations.length>3?`等 ${missingStations.length} 处`:""}`:"")
          +(!done && !searching && failed?"（部分资料未能读取）":"");
        paint();
        if (selection.fittedLine && !selection.cameraReleased) fitSelection();
        return done;
      }
      const livePins=same && line && line.length===names.length && line.every((s,i)=>s[0]===names[i]) &&
        AtlasPrefs.value.mode==="online" && navigator.onLine!==false ? source.lookupMissing || [] : [];
      if (publish(covered.size<total || livePins.length>0) || (covered.size===total && !livePins.length)) return;
      const prechecked=same && idx.trainDay && (!selection.serviceDay || selection.serviceDay===idx.trainDay);
      const fromTrains=async (active,progress)=>{
        if (!prechecked && line && agrees(names,line.map(s=>s[0]))) {
          await supplementFromTrains({title,names,line,serviceDay:selection.serviceDay,pins,positions,covered,add,read,decode,metres,
            live:active,progress});
        }
      };
      if (!same) {
        // Independent fallback sources: publish each verified contribution on arrival.
        // Only a complete line (or a changed selection) can end pending work early.
        let finished=false, signalFull;
        const full=new Promise(resolve=>{signalFull=resolve;});
        const active=()=>live() && !finished;
        function progress() {
          if (active() && publish(true)) { finished=true; signalFull(); }
        }
        async function merge(kind) {
          const rows=await group(kind,title);
          if (!active() || !rows) return;
          const before=covered.size;
          if (kind==="sections" && agrees(names,rows.nodes)) {
            const reversed=!rows.nodes.every((n,i)=>n===names[i]);
            for (const [a,b,s] of rows.edges) {
              const shape=decode(s);
              if (reversed) add(total-b,total-a,shape.reverse()); else add(a,b,shape);
            }
          } else if (kind==="lines") for (const [a,b,s] of rows) {
            // A named edge can only be reused between adjacent, unambiguous occurrences.
            const i=positions.get(a),j=positions.get(b);
            if (!(i>=0&&j>=0&&Math.abs(i-j)===1)) continue;
            const shape=decode(s);
            if(i<j) add(i,j,shape); else add(j,i,shape.reverse());
          }
          if (covered.size!==before) progress();
        }
        const sources=[merge("sections"),merge("lines"),fromTrains(active,progress)];
        await Promise.race([full,Promise.all(sources.map(job=>job.catch(()=>{
          if (active()) failed=true; // one unreadable edition must not discard a healthy source
        })))]);
        if (finished) { ctrl.abort(); return; } // remaining sources are redundant
      } else {
        const findPins=async()=>{
          if (!livePins.length) return;
          const queryLine=source.lookupKilometres?.length===line.length ? line.map(([n],i)=>[n,source.lookupKilometres[i]]) : line;
          await LineStationLookup.resolve(livePins,rawSlots,queryLine,ctrl.signal,updates=>{
            if(!live() || AtlasPrefs.value.mode!=="online") return;
            for(const {i,p,ref} of updates) {
              pins.set(names[i],p);
              (selection.onlineSources ||= {})[i]=ref;
            }
            stops=rawSlots.flatMap((p,i)=>valid(p)?[[names[i],p]]:[]);
            publish(true);
          },lookupPaths,source.lookupHeld);
        };
        await Promise.all([fromTrains(live,()=>publish(true)),findPins()].map(job=>job.catch(()=>{
          if(live()) failed=true;
        })));
      }
      if (live()) publish();
    } catch {
      if (live()) {
        selection.overview={...selection.overview,state:selection.overview?.sections||selection.overview?.stations?"partial":"unavailable",retryable:true};
        note("全线资料未载完，已保留当前轨迹");
      }
    } finally {
      clearTimeout(selection.timer);
    }
  }
  function stopColors(source) {
    const colors=typeof source==="function" ? source() : source;
    return colors?.length ? colors : [AtlasPrefs.value.focusColor];
  }
  function station(name,id,p,colors) {
    if (current?.stops.some(([n,,key])=>id && key ? key===id : n===name)) {
      if ($("infoPanel").dataset.lineSheet==="compact") stationSheet("expanded");
      return;
    }
    if (p) set(name,[],[[name,p,id,colors]]);
    else clear();
  }
  function fitFullLine(bounds, maxZoom, paths, stops) {
    if (!bounds.isValid()) return;
    frame = {bounds, maxZoom, paths, stops};
    applyFrame(frame);
  }
  // Keep the usual centred 80% view if no actual track or station meets a control.
  // Otherwise try sliding at the same zoom; reduce scale only if that cannot fit.
  function avoidControls(target,area,obstacles) {
    if (!obstacles.length) return null;
    const [l,t,r,b]=area, cx=(l+r)/2,cy=(t+b)/2,width=r-l,height=b-t;
    const nw=map.project(target.bounds.getNorthWest(),0),se=map.project(target.bounds.getSouthEast(),0);
    const dx=Math.abs(se.x-nw.x),dy=Math.abs(se.y-nw.y), world=nw.add(se).divideBy(2);
    const preferred=Math.min(width*.8/(dx||1e-12),height*.8/(dy||1e-12),map.getZoomScale(target.maxZoom??map.getMaxZoom(),0));
    // Obstacle edges already include room for the station ring. Contact at an edge is safe.
    const crossesBox=(x,y,a,d,e)=>Math.max(x,a)>e[0]&&Math.min(x,a)<e[2]&&Math.max(y,d)>e[1]&&Math.min(y,d)<e[3];
    if (!obstacles.some(o=>crossesBox(cx-dx*preferred/2,cy-dy*preferred/2,cx+dx*preferred/2,cy+dy*preferred/2,o))) return null;
    if (target.paths || target.stops) {
      // Clip line segments, not just vertices: a long segment can cross a small overlay between its endpoints.
      const boxes=obstacles.map(([x,y,a,d])=>L.bounds([(x-cx)/preferred+world.x,(y-cy)/preferred+world.y],[(a-cx)/preferred+world.x,(d-cy)/preferred+world.y]));
      if (!target.zeroGeometry) target.zeroGeometry={
        paths:(target.paths||[]).map(part=>part.map(ll=>map.project(ll,0))),
        stops:(target.stops||[]).map(ll=>map.project(ll,0))
      };
      const {paths,stops}=target.zeroGeometry;
      const hit=boxes.some(box=>stops.some(p=>box.contains(p))||
        paths.some(part=>part.some((p,i)=>i>0&&L.LineUtil.clipSegment(part[i-1],p,box))));
      if (!hit) return null;
    }
    const gutter=Math.min(12,width*.1,height*.1);
    function place(scale) {
      const rx=dx*scale/2,ry=dy*scale/2;
      const minX=l+gutter+rx,maxX=r-gutter-rx,minY=t+gutter+ry,maxY=b-gutter-ry;
      if (minX>maxX||minY>maxY) return null;
      const xs=new Set([cx,minX,maxX]),ys=new Set([cy,minY,maxY]);
      for (const [x,y,a,d] of obstacles) {xs.add(x-rx);xs.add(a+rx);ys.add(y-ry);ys.add(d+ry);}
      let best=null,bestDistance=Infinity;
      for (const x of xs) for (const y of ys) {
        if (x<minX||x>maxX||y<minY||y>maxY) continue;
        const dist=(x-cx)**2+(y-cy)**2;
        if (dist>=bestDistance || obstacles.some(o=>crossesBox(x-rx,y-ry,x+rx,y+ry,o))) continue;
        bestDistance=dist;best={x,y,scale};
      }
      return best;
    }
    let chosen=place(preferred);
    if (!chosen) {
      let low=0,high=preferred;
      for (let i=0;i<12;i++) {
        const mid=(low+high)/2,solution=place(mid);
        if (solution) {chosen=solution;low=mid;} else high=mid;
      }
    }
    if (!chosen) return null;
    const z=Math.max(map.getMinZoom(),map.getScaleZoom(chosen.scale,0));
    const mid=map.project(target.bounds.getNorthWest(),z).add(map.project(target.bounds.getSouthEast(),z)).divideBy(2);
    return {zoom:z,center:map.unproject(mid.add(map.getSize().divideBy(2)).subtract([chosen.x,chosen.y]),z)};
  }
  function applyFrame(target) {
    map.invalidateSize({pan:false});
    const size = map.getSize();
    if (!size.x || !size.y) return;
    const viewport = map.getContainer().getBoundingClientRect();
    let left = 0, right = 0, top = 0, bottom = 0;
    for (const panel of document.querySelectorAll(".app-shell.workspace-open > .left-rail,.app-shell > .right-panel,#mapTopbar,#playbackBar")) {
      if (panel.hidden || panel.hasAttribute("data-ui-folded") || getComputedStyle(panel).visibility === "hidden") continue;
      const rect = panel.getBoundingClientRect();
      if (rect.right <= viewport.left || rect.left >= viewport.right || rect.bottom <= viewport.top || rect.top >= viewport.bottom) continue;
      if (panel.id === "mapTopbar") {
        top = Math.max(top, rect.bottom - viewport.top);
      } else if (panel.id === "playbackBar" || (panel.matches(".info-panel") && matchMedia("(max-width: 900px)").matches && rect.top > viewport.top + size.y * .2)) {
        bottom = Math.max(bottom, viewport.bottom - rect.top);
      } else if (panel.matches(".left-rail")) {
        left = Math.max(left, rect.right - viewport.left);
      } else {
        right = Math.max(right, viewport.right - rect.left);
      }
    }
    // When a phone drawer covers almost the entire map, fit for the map revealed on dismissal.
    if (size.x - left - right < 96) { left = 0; right = 0; }
    if (matchMedia("(max-width:520px)").matches) {
      for (const panel of document.querySelectorAll("#lineFocusBar,#footprintBar,.map-notices")) {
        const rect=panel.getBoundingClientRect();
        if (!rect.width || !rect.height || rect.right<=viewport.left+left || rect.left>=viewport.right-right ||
            getComputedStyle(panel).visibility==="hidden") continue;
        const below=rect.bottom-viewport.top+4;
        if (below<=size.y-bottom-64) top=Math.max(top,below);
      }
    }
    const area=[left,top,size.x-right,size.y-bottom];
    const insetX=(area[2]-left)*.10,insetY=(area[3]-top)*.10;
    if (insetX<=0||insetY<=0) return;
    const margin=Math.ceil(Math.max(10,5*AtlasPrefs.value.stationRadiusMultiplier+4));
    const obstacles=[];
    for (const el of document.querySelectorAll(floatingUI)) {
      const rect=el.getBoundingClientRect();
      if (!rect.width||!rect.height||getComputedStyle(el).visibility==="hidden") continue;
      const x=Math.floor(rect.left-viewport.left)-margin,y=Math.floor(rect.top-viewport.top)-margin;
      // Leaflet changes the scale caption's width after every fit. Reserve its full
      // footprint so the result of a fit cannot trigger a different fit in turn.
      const rightEdge=el.id==="mapScale"?Math.max(rect.right,rect.left+100+(el.querySelector("[data-fold]")?.offsetWidth||0)+12):rect.right;
      const a=Math.ceil(rightEdge-viewport.left)+margin,d=Math.ceil(rect.bottom-viewport.top)+margin;
      if (x<area[2]&&a>left&&y<area[3]&&d>top) obstacles.push([x,y,a,d]);
    }
    const layout = [size.x,size.y,...area,...obstacles.flat()].join();
    if (target.layout === layout) return;
    target.layout = layout;
    const adjusted=avoidControls(target,area,obstacles);
    // Quarter-step snapping can shrink a second time. Only this synchronous fit uses a continuous zoom.
    const snap = map.options.zoomSnap;
    fitting = true;
    try {
      map.options.zoomSnap = 0;
      if (adjusted) map.setView(adjusted.center,adjusted.zoom,{animate:false});
      else map.fitBounds(target.bounds, {paddingTopLeft:[left + insetX,top + insetY],
        paddingBottomRight:[right + insetX,bottom + insetY],maxZoom:target.maxZoom,animate:false});
    } finally { map.options.zoomSnap = snap; fitting = false; }
  }
  function fitSelection(maxZoom = 15) {
    if (!current?.fittedLine || current.cameraReleased) return;
    const paths=[...current.parts,...(current.backing || [])],stops=current.stops.map(s=>s[1]);
    for (const {samples} of current.extra.values()) {
      for (const {path} of samples) paths.push(path);
    }
    const bounds=L.latLngBounds(stops);
    for (const path of paths) bounds.extend(L.latLngBounds(path));
    fitFullLine(bounds,maxZoom,paths,stops);
  }
  function metro(city,route,{fit = false} = {}) {
    const detail=state.metroCityLayers.get(city.id);
    const members=(detail?.routeLines || []).filter(e=>e.route.id===route.id);
    const parts=members.flatMap(e=>e.line.getLatLngs());
    const stations = new Map((detail?.detail.stations || []).filter(s=>s.routes?.some(r=>r.id===route.id)).map(s=>[s.id,s]));
    for (const s of route.stops || []) if (s.coordinate && !stations.has(s.id)) stations.set(s.id,s);
    const stops=[...stations.values()]
      .map(s=>[s.name,pointToLatLng(s.coordinate),s.id,()=>metroStopColors(detail,s)]).filter(([,p])=>p);
    const styles=members.flatMap(e=>e.line.getLatLngs().map(()=>()=>({color:e.construction ? "#d5dce0" :
      AtlasPrefs.value.showsMetroColors && e.route.color, dashArray:e.line.options.dashArray})));
    set(metroRouteLabel(route),parts,stops,{fittedLine:fit,styleForPart:i=>styles[i](),
      selectStop:(_name,id)=>{const s=detail.detail.stations.find(s=>s.id===id);if(s) selectMetroStation(city,s,{pan:false});}});
    if (fit) fitSelection();
  }
  function closestPart(parts,at) {
    const target=map.project(at);
    let best=null,distance=Infinity;
    for(const part of parts) for(let i=1;i<part.length;i++) {
      const d=L.LineUtil.pointToSegmentDistance(target,map.project(part[i-1]),map.project(part[i]));
      if(d<distance){distance=d;best=part;}
    }
    return best;
  }
  async function directory(title,rows,names,fit=false,serviceDay=null) {
    if (current?.directory && current.title===title && current.serviceDay===serviceDay && current.requested?.length===names.length &&
        names.every((n,i)=>n===current.requested[i]) && current.overview?.state!=="unavailable" && !current.overview?.retryable) {
      if (fit) {current.fittedLine=true;current.cameraReleased=false;stationSheet("compact");fitSelection();}
      return current.work;
    }
    const selection=set(title,[],rows,{directory:true,fittedLine:fit,requested:[...names],serviceDay,match:{name:title},note:"正在补全全线…",selectStop:n=>selectStation(n,{pan:false})});
    if (!selection) return;
    if (fit && rows.length) {
      const stops=rows.map(r=>r[1]);fitFullLine(L.latLngBounds(stops),13,[],stops);
    }
    selection.work=complete(selection,title,names);
    return selection.work;
  }
  function endDirectory(title) { if(current?.directory && (!title || title===current.title)) clear(); }
  async function offline(id){
    const r=await RailOffline.resolve(id);if(!r)return;
    const s=set(r[1],[],[],{directory:true,fittedLine:true,note:"正在读取离线轨迹…"});
    if(s)await CNRailMapBridge.fill(s,id,()=>current===s,paint,fitSelection);
  }
  return {setup,clear,set,station,metro,closestPart,directory,offline,endDirectory,addTracks,addTile,fitFullLine,fitSelection,
    get active(){return current;},refresh:()=>{if (current) paint();}};
})();
