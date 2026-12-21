// Keys match the native map configuration. Keep browser-only data sources explicit.
const AtlasPrefs = (() => {
  const categories = {
    speed350:["350+ km/h","#d7303f"], speed300:["300–349 km/h","#e96825"], speed250:["250–299 km/h","#b58b00"],
    speed200:["200–249 km/h","#39864a"], speed160:["160–199 km/h","#007f99"], below160:["低于 160 km/h","#3972c3"],
    unknown:["速度未知","#76818c"], urban:["城市轨道","#526672"], freight:["货运专线","#8b5aa6"], branch:["地方支线","#93704c"],
    service:["站场与联络轨道","#a8b0b6"], construction:["在建与规划","#bb8b3b"], disused:["停用","#877d8d"], abandoned:["废弃与拆除","#827a73"]
  };
  const networks = {railway:"铁路",metro:"地铁",lightRail:"轻轨与单轨",tram:"有轨电车",industrial:"工业与专用铁路",narrowGauge:"窄轨",other:"其他轨道"};
  const minZoom = {urban:8,metro:8,lightRail:8,tram:8,freight:8,branch:8,industrial:9,narrowGauge:9,construction:10,disused:10,abandoned:10,service:15};
  // A field split out of an older group inherits the saved group value once.
  const surfaceGroups = [
    ["panelBackgroundOpacity", "panel", "工作区", 1],
    ["inspectorBackgroundOpacity", "inspector", "要素栏", 1],
    ["assistantOpacity", "assistant", "地图问答", 1, "inspectorBackgroundOpacity"],
    ["topbarOpacity", "topbar", "顶部栏", .84],
    ["playbackOpacity", "playback", "旅行播放栏", .88],
    ["legendOpacity", "legend", "图例", .88],
    ["zoomOpacity", "zoom", "缩放按钮", .88, "legendOpacity"],
    ["coordinatesOpacity", "coordinates", "中心经纬度", .82, "statusOpacity"],
    ["scaleOpacity", "scale", "比例尺", .82, "statusOpacity"],
    ["statusOpacity", "status", "地图状态", .82],
    ["creditsOpacity", "credits", "地图来源与版权条", .82, "statusOpacity"],
    ["infoOpacity", "info", "地点资料浮窗", .88],
    ["lineFocusOpacity", "lineFocus", "高亮线路栏", .88, "infoOpacity"],
    ["historyOpacity", "history", "时光机地图浮窗", .88, "infoOpacity"],
    ["stationDialogOpacity", "stationDialog", "经停表", .88, "infoOpacity"],
    ["chatHistoryOpacity", "chatHistory", "问答历史", .88, "infoOpacity"],
    ["favoriteEditorOpacity", "favoriteEditor", "编辑收藏", .88, "infoOpacity"],
    ["noticeOpacity", "notice", "底图提示", .88],
    ["mapErrorOpacity", "mapError", "地图错误", .88, "noticeOpacity"],
    ["toastOpacity", "toast", "操作提示", .88, "noticeOpacity"],
    ["shelfOpacity", "shelf", "恢复架", .88]
  ];
  const surfaceFields = new Map(surfaceGroups.map(([field,group]) => [group,field]));
  const surfaceDefaults = Object.fromEntries(surfaceGroups.map(([field,,,initial]) => [field,initial]));
  const surfaceModes = {glass:"玻璃感（默认）",translucent:"半透明",text:"纯文字（无底色）"};
  const defaults = {
    automaticDetail:true,showsNationalMetroOverview:true,showsStations:true,showsStationLayouts:true,showsLabels:true,showsMetroColors:true,prioritizesUrbanTransit:false,
    showsStationOutlines:true,showsConcourses:true,showsPlatforms:true,showsPassengerPassages:true,showsPlatformNumbers:true,
    showsStationEntrances:true,showsPassageSigns:true,
    categories:Object.keys(categories),networks:Object.keys(networks),forcedCategories:[],forcedNetworks:[],hiddenRoutes:[],
    metroWidthScale:1,railwayWidthScale:1,stationRadiusMultiplier:1.25,depotBrightness:.5,railwayPattern:true,viewportBuffer:.2,
    basemapDarkness:0,prefersChineseSatelliteLabels:false,mapAppearance:"system",mode:"online",uiScale:1,fontScale:1,assistantFontScale:1,satelliteLabelScale:1,stationLabelScale:1,transitLabelScale:1,highlightLabelScale:1,platformLabelScale:1,stationLabelDensity:1,buttonScale:1,panelScale:1,spacingScale:1,panelWidth:320,inspectorWidth:380,panelSize:"medium",panelLayout:"floating",
    inspectorLayout:"docked",panelVisible:false,statusVisible:true,surfaceMode:"glass",surfaceOverrides:{},surfaceGroupOpacity:1,...surfaceDefaults,
    assistantPresentation:"sidebar",statusX:0,statusY:0,focusColor:"#D45212"
  };
  const ranges = {metroWidthScale:[.5,2],railwayWidthScale:[.5,2],stationRadiusMultiplier:[.5,3],depotBrightness:[.1,1],
    viewportBuffer:[0,.5],basemapDarkness:[0,1],uiScale:[.75,1.6],fontScale:[.75,1.6],assistantFontScale:[.75,2],satelliteLabelScale:[.75,1.8],stationLabelScale:[.6,2],transitLabelScale:[.6,2],highlightLabelScale:[.6,2],platformLabelScale:[.6,2],stationLabelDensity:[.6,2],buttonScale:[.7,1.5],panelScale:[.75,1.5],spacingScale:[.6,1.5],panelWidth:[250,560],inspectorWidth:[200,560],
    surfaceGroupOpacity:[0,1],...Object.fromEntries(surfaceGroups.map(([field]) => [field,[0,1]])),statusX:[-2000,2000],statusY:[-2000,2000]};
  const enums = {mode:["online","cached","offline"],mapAppearance:["system","light","dark"],panelSize:["small","medium","large"],panelLayout:["floating","docked"],
    inspectorLayout:["floating","docked"],assistantPresentation:["sidebar","floating","window"],surfaceMode:Object.keys(surfaceModes)};
  const key = "railway-atlas-map-settings-v1";
  let p = {...defaults}, filter = "";
  const make = (tag, text) => Object.assign(document.createElement(tag), text == null ? {} : {textContent:text});
  function validated(input) {
    if (!input || typeof input!=="object" || Array.isArray(input)) throw Error("地图设置应为对象");
    const result = {...defaults};
    for (const k of Object.keys(defaults)) {
      if (!Object.hasOwn(input,k)) continue;
      const val = input[k], d = defaults[k];
      let ok;
      if (k==="surfaceOverrides") {
        if (!val || typeof val !== "object" || Array.isArray(val)) throw Error("浮窗表面设置无效");
        result[k]={};
        for (const [group,mode] of Object.entries(val)) {
          if (!surfaceFields.has(group)) continue;
          if (typeof mode!=="string" || !Object.hasOwn(surfaceModes,mode)) throw Error(`浮窗表面模式无效：${group}`);
          result[k][group]=mode;
        }
        continue;
      } else if (Array.isArray(d)) {
        const allowed = k.toLowerCase().includes("categor") ? categories : k.toLowerCase().includes("network") ? networks : null;
        ok = Array.isArray(val) && val.length <= 10000 && val.every(v => typeof v === "string" && v.length <= 500 && (!allowed || Object.hasOwn(allowed,v)));
      } else if (ranges[k]) ok = Number.isFinite(val) && val >= ranges[k][0] && val <= ranges[k][1];
      else if (enums[k]) ok = enums[k].includes(val);
      else if (k==="focusColor") ok=typeof val==="string" && /^#[0-9a-f]{6}$/i.test(val);
      else ok = typeof val === "boolean";
      if (!ok) throw Error(`地图设置字段无效：${k}`);
      result[k] = Array.isArray(val) ? [...new Set(val)] : val;
    }
    for (const [field,,,,legacy] of surfaceGroups) {
      if (legacy && !Object.hasOwn(input,field)) result[field]=result[legacy];
    }
    return result;
  }
  function restore() {
    const saved = readStored(key,null);
    try { p = validated(saved || {}); } catch { p = {...defaults}; }
    if (!saved && !readStored(STORAGE.layers,null)) p.mapAppearance = "dark";
    if (state.assistantWindow) {
      applySizing();
      // A separate question window has no map and never calls setup().
      window.addEventListener("storage",event=>{
        if (event.key!==key && event.key!==null) return;
        try { p=validated(readStored(key,null)||{}); } catch { return; }
        applySizing();
      });
    }
    applySurface();
    MapWindows.setup();
  }
  function persist() { writeStored(key,p); }
  function classify(t, urbanHint = false) {
    const lifecycle = ["abandoned","razed","disused","construction","proposed","planned"].find(k =>
      [t.state,t.status,t.railway,t.feature,t.subclass,t.route].includes(k) ||
      [t[k],t[`${k}:railway`],t[`${k}:route`],t[`railway:${k}`]].some(v => v && !/^(no|0|false|none)$/i.test(String(v))));
    const kinds = [t["construction:railway"],t["proposed:railway"],t["railway:construction"],t["railway:proposed"],t["construction:route"],t["proposed:route"],
      t.construction,t.proposed,t.railway,t.feature,t.subclass,t.kind,t.station,t.route,t.route_type,t["disused:railway"],t["abandoned:railway"]];
    const type = kinds.find(v=>["light_rail","monorail","tram","subway","narrow_gauge","funicular","miniature"].includes(v));
    const network = {light_rail:"lightRail",monorail:"lightRail",subway:"metro",tram:"tram",narrow_gauge:"narrowGauge",funicular:"other",miniature:"other"}[type]
      || (urbanHint ? "metro" : /^(industrial|military|test)$/.test(t.usage) || t.service==="spur" || t.ownership==="private" ? "industrial" : "railway");
    const urban = ["lightRail","metro","tram"].includes(network);
    let category;
    if (lifecycle) category = lifecycle==="disused" ? "disused" : ["abandoned","razed"].includes(lifecycle) ? "abandoned" : "construction";
    else if (urban) category = "urban";
    else if (t.service && t.service !== "no" || t.depot==="yes") category = "service";
    else if (["freight","industrial"].includes(t.usage) || t["railway:traffic_mode"]==="freight" || t.freight==="yes" && t.passenger==="no") category = "freight";
    else if (t.usage==="branch") category = "branch";
    else {
      const speeds = [t.maxspeed,t["maxspeed:forward"],t["maxspeed:backward"]].flatMap(v=>String(v ?? "").split(";"))
        .map(v=>v.trim().match(/^(\d+(?:\.\d+)?)\s*(mph|km\/h|kmh|kph)?$/i)).filter(Boolean)
        .map(m=>Number(m[1]) * (m[2]?.toLowerCase()==="mph" ? 1.609344 : 1));
      const speed = Math.max(...speeds);
      category = speeds.length ? [350,300,250,200,160].map(n=>speed>=n ? "speed"+n : "").find(Boolean) || "below160" : "unknown";
    }
    return {network,category,urban,priority:urban || /^(commuter|suburban)$/.test(t.service || t.train || "")};
  }
  function visible(f, z, {overview=false, station=false}={}) {
    if (station && !p.showsStations) return false;
    if (p.mode==="offline" && overview) return false;
    if (overview && f.urban && !p.showsNationalMetroOverview) return false;
    const priority = p.prioritizesUrbanTransit && f.priority;
    const lifecycle = ["construction","disused","abandoned"].includes(f.category);
    if ((!priority && !p.networks.includes(f.network)) || ((!priority || lifecycle) && (!station || lifecycle) && !p.categories.includes(f.category))) return false;
    if (!p.automaticDetail) return true;
    if (station && z<8) return false;
    const sourceOverview = overview && f.urban && p.showsNationalMetroOverview;
    return (sourceOverview || p.forcedNetworks.includes(f.network) || z >= (minZoom[f.network] || 0)) &&
      (station && !lifecycle || sourceOverview && !lifecycle || p.forcedCategories.includes(f.category) || z >= (minZoom[f.category] || 0));
  }
  function routeKey(city,r) {
    return r.tags?.["atlas:paletteIdentity"] || r.tags?.["atlas:routeMaster"] ||
      `${city}|${r.ref || r.tags?.ref || r.id}`;
  }
  const resolvedRoutes = new Map();
  function indexRoutes() {
    resolvedRoutes.clear();
    for (const {city,route:r} of state.metroRecords) resolvedRoutes.set(r.id,routeKey(city,r));
    for (const d of state.metroDetails.values()) for (const r of d.routes) if (!resolvedRoutes.has(r.id)) resolvedRoutes.set(r.id,routeKey(d.name,r));
  }
  const visibleRoute = (city,r) => !p.hiddenRoutes.includes(resolvedRoutes.get(r.id) || routeKey(city,r));
  function paintSurface(el) {
    const group = el.dataset.uiSurface;
    const alpha = p[surfaceFields.get(group)] * p.surfaceGroupOpacity;
    const mode = alpha === 0 ? "text" : p.surfaceOverrides[group] || p.surfaceMode;
    el.dataset.uiPaint = mode;
    el.style.setProperty("--paint-alpha", mode === "text" ? 0 : alpha);
  }
  function applySurface() {
    const root = document.documentElement;
    root.dataset.uiSurfaceMode = p.surfaceMode;
    root.toggleAttribute("data-apple-ui", /Mac|iPad|iPhone|iPod/i.test(navigator.platform));
    document.querySelectorAll("[data-ui-surface]").forEach(paintSurface);
  }
  function applySizing() {
    const root = document.documentElement.style;
    const bounded=(value,lo,hi)=>Math.min(hi,Math.max(lo,value));
    root.setProperty("--font-factor",bounded(p.fontScale,.70/p.uiScale,2/p.uiScale));
    root.setProperty("--assistant-factor",bounded(p.assistantFontScale,.70/p.uiScale,2.4/p.uiScale));
    root.setProperty("--satellite-factor",p.satelliteLabelScale);
    state.satelliteLabels?.setLabelScale(p.satelliteLabelScale);
    root.setProperty("--button-factor",bounded(p.buttonScale,.65/p.uiScale,1.7/p.uiScale));
    root.setProperty("--panel-factor",p.panelScale);
    root.setProperty("--space-factor",p.spacingScale);
    root.setProperty("--left-size",Math.max(250,p.panelWidth*p.panelScale)+"px");
    root.setProperty("--right-size",Math.max(220,p.inspectorWidth*p.panelScale)+"px");
    const oldPlatform=root.getPropertyValue("--platform-scale");
    root.setProperty("--ui-scale",p.uiScale);
    root.setProperty("--platform-scale",p.uiScale*p.platformLabelScale);
    if(state.map){
      StationLabels.schedule();
      if(oldPlatform!==root.getPropertyValue("--platform-scale")) StationLayoutLayer.refresh();
    }
    if (!$("assistantPanel").hidden && $("questionInput").value) resizeQuestion();
    root.setProperty("--left-height",Math.min(96,({small:43,medium:70,large:96})[p.panelSize]*p.panelScale)+"%");
  }
  function apply(redraw=true) {
    applySizing();
    const shell=document.querySelector(".app-shell");
    shell.dataset.leftLayout=p.panelLayout; shell.dataset.rightLayout=p.inspectorLayout;
    applySurface();
    const status=document.querySelector(".map-status");status.hidden=!p.statusVisible;
    if (!state.map) return;
    $("basemapModeNote").hidden=p.mode==="online";
    window.dispatchEvent(new Event("atlas-network-mode"));
    $("baseLayer").disabled=$("darkStreetPreset").disabled=p.mode!=="online";
    updateBasemapAppearance();
    StationLabels.schedule();
    $("assistantPanel").classList.toggle("floating",p.assistantPresentation==="floating");
    if (redraw) {setBaseLayer($("baseLayer").value); drawMetro(); RailMapLayers.toggle(true);LineFocus.refresh();recolorJourney();}
    requestAnimationFrame(()=>state.map.invalidateSize({pan:false}));
  }
  function change(k,v,redraw=true) {
    p[k]=v;persist();
    if (k==="surfaceMode" || k==="surfaceGroupOpacity" || Object.hasOwn(surfaceDefaults,k)) applySurface();
    else if (k==="prefersChineseSatelliteLabels") updateBasemapAppearance();
    else if (k==="focusColor") {
      recolorJourney();LineFocus.refresh();
      for (const b of document.querySelectorAll("[data-focus-ink]")) b.setAttribute("aria-pressed",b.dataset.focusInk===v.toUpperCase());
      const picker=$("pref-focusColor");if(picker)picker.value=v;
    } else apply(redraw);
  }
  function section(parent,id,title,open=true) {
    const d=make("details");d.append(make("summary",title)); const old=readStored("railway-atlas-layer-folds",{});
    d.open=old[id] ?? open; d.ontoggle=()=>writeStored("railway-atlas-layer-folds",{...readStored("railway-atlas-layer-folds",{}),[id]:d.open});
    parent.append(d);return d;
  }
  function check(parent,id,title,on,callback) {
    const label=make("label");label.className="toggle-row";const input=make("input");input.type="checkbox";input.id="pref-"+id;
    input.checked=on;input.onchange=()=>callback(input.checked);label.append(input,document.createTextNode(title));parent.append(label);
  }
  function button(parent,title,callback) {const b=make("button",title);b.type="button";b.className="text-button";b.onclick=callback;parent.append(b);}
  function routeList() {
    const box=$("routeVisibility");if (!box) return; box.replaceChildren();indexRoutes();
    const byKey = new Map();
    function add(city,r) { const k=resolvedRoutes.get(r.id), name=`${city} · ${r.ref || r.tags?.ref || r.name}`;if (!byKey.has(k)) byKey.set(k,name); }
    for (const {city,route} of state.metroRecords) add(city,route);
    for (const detail of state.metroDetails.values()) for (const r of detail.routes) add(detail.name,r);
    const rows=[...byKey].filter(([,name])=>name.toLowerCase().includes(filter.toLowerCase())).sort((a,b)=>a[1].localeCompare(b[1],"zh"));
    const render=(start=0)=>{for (const [k,n] of rows.slice(start,start+60)) check(box,"route-"+k,n,!p.hiddenRoutes.includes(k),on=>{
      change("hiddenRoutes",on?p.hiddenRoutes.filter(v=>v!==k):[...new Set([...p.hiddenRoutes,k])]);
    });if(rows.length>start+60)button(box,"继续显示",e=>{e.target.remove();render(start+60);});};render();
  }
  function controls() {
    const l=$("mapLayers"),s=$("mapSettings");l.replaceChildren();s.replaceChildren();
    const basemap=$("basemapDisplayControls"), station=$("stationDisplayControls");
    basemap.replaceChildren();station.replaceChildren();
    const toggle=(parent,k,title,redraw)=>check(parent,k,title,p[k],on=>change(k,on,redraw));
    function range(parent,k,title,step,redraw=true){
      const label=make("label",title+" "),output=make("output",String(p[k])),input=make("input");
      Object.assign(input,{id:"pref-"+k,type:"range",min:ranges[k][0],max:ranges[k][1],step,value:p[k]});
      input.oninput=()=>{output.value=input.value;};input.onchange=()=>change(k,Number(input.value),redraw);label.append(output,input);parent.append(label);
    }
    function select(parent,k,title,values,callback) {
      const label=make("label",title),el=make("select");el.id="pref-"+k;
      for (const [v,n] of Object.entries(values)) el.add(new Option(n,v));el.value=p[k];
      el.onchange=()=>{change(k,el.value,k==="mode");callback?.();};label.append(el);parent.append(label);
    }
    const names=$("satelliteLabelControls");
    names.replaceChildren();
    toggle(names,"prefersChineseSatelliteLabels","优先显示中文地名",false);
    select(basemap,"mapAppearance","地图外观",{system:"跟随系统",light:"浅色",dark:"深色"});
    range(basemap,"basemapDarkness","底图暗化",.05,false);
    const vis=section(l,"visibility","线路显示");vis.classList.add("field-group");
    const visGrid=make("div");visGrid.className="toggle-grid";vis.append(visGrid);
    toggle(visGrid,"automaticDetail","随缩放调整图层");toggle(visGrid,"showsNationalMetroOverview","全国城市轨道概览");
    // 城轨增量更新不常用，放到“数据来源与区域地图”里。
    const sources=$("layerSources"), oldUpdater=$("updateNationalMetro");oldUpdater?.parentElement?.remove();
    const updateBox=make("div");updateBox.className="metro-update";
    const updater=make("button","检查城轨增量更新");updater.id="updateNationalMetro";updater.className="text-button";updater.type="button";
    updater.onclick=()=>MetroUpdates.sync();
    const edition=make("p");edition.id="metroUpdateStatus";edition.className="panel-note";edition.setAttribute("role","status");
    const auto=make("label");auto.className="toggle-row";
    const tick=make("input");tick.type="checkbox";tick.id="metroAuto";
    auto.append(tick,"在线时每日自动更新城轨");
    updateBox.append(updater,edition,auto);sources.insertBefore(updateBox,sources.querySelector("label"));MetroUpdates.status();
    MetroUpdates.schedule(tick);
    toggle(visGrid,"prioritizesUrbanTransit","优先显示都市轨道");toggle(station,"showsStations","车站位置");toggle(station,"showsLabels","放大后显示站名");
    toggle(station,"showsStationLayouts","站区细节",false);
    // 七项站区细节收进一个子分组，标题行显示已开几项；不开站区细节时整组隐藏。
    const detailControls=make("details");detailControls.id="stationDetailOptions";detailControls.className="sub-group";
    const detailSummary=make("summary","站区细节图层");const detailValue=make("span");detailValue.className="group-value";
    detailSummary.append(detailValue);detailControls.append(detailSummary);station.append(detailControls);
    const detailKeys=["showsStationOutlines","showsConcourses","showsPlatforms","showsPassengerPassages","showsPlatformNumbers","showsStationEntrances","showsPassageSigns"];
    const countDetails=()=>{detailValue.textContent=`${detailKeys.filter(k=>p[k]).length} / ${detailKeys.length}`;};
    detailControls.addEventListener("change",countDetails);
    for (const [key,title] of [["showsStationOutlines","车站轮廓 · Z14"],["showsConcourses","站厅轮廓 · Z15"],["showsPlatforms","站台（面、线或点）· Z15"],
      ["showsPassengerPassages","乘客通道 · Z16"],["showsPlatformNumbers","站台号 · Z16"],
      ["showsStationEntrances","出入口与方向 · Z16"],["showsPassageSigns","通道标识 · Z16"]]) toggle(detailControls,key,title,false);
    countDetails();
    const load=make("button","重新查询当前站区");load.className="text-button";load.type="button";load.id="loadStationLayouts";load.hidden=true;
    load.onclick=StationLayoutLayer.supplement;station.append(load);
    const detailStatus=make("p");detailStatus.className="panel-note";detailStatus.id="stationLayoutStatus";detailStatus.hidden=true;
    detailStatus.setAttribute("role","status");station.append(detailStatus);
    toggle(visGrid,"showsMetroColors","使用地铁线路色");
    function preset(high) {p.categories=high?Object.keys(categories).slice(0,4):Object.keys(categories);p.forcedCategories=high?[]:[...p.categories];persist();controls();apply();}
    const presets=make("div");presets.className="group-tools";vis.append(presets);
    button(presets,"全部显示",()=>preset(false));button(presets,"仅高铁",()=>preset(true));
    for(const [group,title,entries] of [["categories","速度、用途与状态",Object.entries(categories).map(([k,v])=>[k,v[0]])],["networks","轨道网络",Object.entries(networks)]]) {
      const box=section(l,group,title,false), forced=group==="networks"?"forcedNetworks":"forcedCategories";
      box.classList.add("field-group");const value=make("span");value.className="group-value";
      const count=()=>{value.textContent=`${p[group].filter(k=>entries.some(([key])=>key===k)).length} / ${entries.length}`;};
      count();box.querySelector("summary").append(value);
      const target=make("div");target.className="toggle-grid";box.append(target);target.addEventListener("change",count);
      for(const [k,n] of entries)check(target,k,n,p[group].includes(k),on=>{
        p[group]=p[group].filter(v=>v!==k);p[forced]=p[forced].filter(v=>v!==k);
        if(on){p[group].push(k);p[forced].push(k);}persist();apply();
      });
    }
    const lines=section(l,"lines","逐线显示城市轨道",false);lines.classList.add("field-group");
    const search=make("input");search.type="search";search.placeholder="搜索城市或线路";search.value=filter;
    search.oninput=()=>{filter=search.value;routeList();};lines.append(search);
    button(lines,"显示全部城市线路",()=>{p.hiddenRoutes=[];p.categories=[...new Set([...p.categories,"urban"])];p.networks=[...new Set([...p.networks,"metro","lightRail","tram"])];persist();controls();apply();});
    const list=make("div");list.id="routeVisibility";lines.append(list);routeList();
    const surfaces=section(s,"componentOpacity","部件透明度");
    const opacityControls=make("fieldset");
    opacityControls.className="surface-ranges";
    opacityControls.append(make("legend","背景透明度（100% 为全透明）"));
    const syncRanges=[];
    const allLabel=make("label","全部地图部件"), allInput=make("input"), allOutput=make("output");
    Object.assign(allInput,{id:"pref-surfaceGroupOpacity",type:"range",min:0,max:100,step:1});
    allLabel.htmlFor=allInput.id;
    allOutput.setAttribute("for",allInput.id);
    allOutput.setAttribute("aria-hidden","true");
    const syncAll=()=>{
      allInput.value=String(Math.round((1-p.surfaceGroupOpacity)*100));
      allOutput.value=allInput.value+"%";
      allInput.setAttribute("aria-valuetext",allOutput.value);
    };
    allInput.oninput=()=>{
      p.surfaceGroupOpacity=1-allInput.valueAsNumber/100;
      syncAll();applySurface();
    };
    allInput.onchange=persist;
    syncAll();allLabel.append(allOutput,allInput);opacityControls.append(allLabel);
    surfaces.append(opacityControls);
    select(surfaces,"surfaceMode","表面模式",surfaceModes);
    const parts=section(surfaces,"individualOpacity","分别调整部件",false);
    parts.className="surface-ranges";
    for (const [field,group,title] of surfaceGroups) {
      if(group==="credits")continue; // retain saved values for older clients
      const item=make("div");
      item.className="surface-item";
      const row=make("label",title), input=make("input"), output=make("output");
      Object.assign(input,{id:"pref-"+field,type:"range",min:0,max:100,step:1});
      row.htmlFor=input.id;
      output.setAttribute("for",input.id);
      const mode=make("select");
      mode.id="pref-mode-"+group;
      mode.setAttribute("aria-label",title+"表面模式");
      for (const [value,name] of Object.entries({inherit:"跟随总设置",...surfaceModes})) mode.add(new Option(name,value));
      mode.onchange=()=>{
        const overrides={...p.surfaceOverrides};
        if (mode.value==="inherit") delete overrides[group];
        else overrides[group]=mode.value;
        p.surfaceOverrides=overrides;
        applySurface();persist();
      };
      function sync() {
        input.value=String(Math.round((1-p[field])*100));
        output.value=input.value+"%";
        input.setAttribute("aria-valuetext",output.value);
        mode.value=p.surfaceOverrides[group] || "inherit";
      }
      input.oninput=()=>{
        p[field]=1-input.valueAsNumber/100;
        sync();
        applySurface();
      };
      input.onchange=persist;
      sync();syncRanges.push(sync);
      row.append(output,input);item.append(row,mode);parts.append(item);
    }
    button(surfaces,"恢复浮窗默认外观",()=>{
      Object.assign(p,surfaceDefaults,{surfaceMode:defaults.surfaceMode,surfaceOverrides:{}});
      p.surfaceGroupOpacity=defaults.surfaceGroupOpacity;
      $("pref-surfaceMode").value=p.surfaceMode;
      syncAll();syncRanges.forEach(sync=>sync());applySurface();persist();
    });
    const source=section(s,"source","地图模式");select(source,"mode","数据来源",{online:"在线与本机缓存",cached:"仅随包与本机缓存",offline:"仅区域地图"});
    const render=section(s,"render","地图绘制");
    button(render,"调整底图与站点",openBasemap);
    const palette=make("fieldset");palette.className="focus-palette";palette.append(make("legend","旅行与无配色要素的高亮色"));
    for (const [name,hex] of [["朱橙","#D45212"],["湖蓝","#237BB5"],["青碧","#008778"],["鸢紫","#8057AB"],["玫红","#BE4771"],["琥珀","#B98213"]]) {
      const b=make("button");b.type="button";b.title=name;b.setAttribute("aria-label",name);b.dataset.focusInk=hex;
      b.setAttribute("aria-pressed",p.focusColor.toUpperCase()===hex);b.style.backgroundColor=hex;
      b.onclick=()=>change("focusColor",hex,false);palette.append(b);
    }
    const label=make("label","自定义 "),picker=make("input");picker.type="color";picker.id="pref-focusColor";picker.value=p.focusColor;
    picker.oninput=()=>change("focusColor",picker.value.toUpperCase(),false);label.append(picker);palette.append(label);render.append(palette);
    // 少用的绘制参数收进子分区，默认折叠；展开状态与其他分区一样记在本机。
    const fine=section(render,"renderFine","线宽与站点大小",false);
    range(fine,"railwayWidthScale","铁路线宽",.05);range(fine,"metroWidthScale","地铁线宽",.05);range(fine,"stationRadiusMultiplier","站点半径",.05);
    toggle(fine,"railwayPattern","铁路轨枕纹理");range(fine,"depotBrightness","站场轨道亮度",.05);range(fine,"viewportBuffer","视野边缘预绘制比例",.05);
    {
      const sizes=section(s,"sizing","界面大小",true);
      sizes.id="interfaceSizing";
      const fields=[
        ["fontScale","界面文字"],["satelliteLabelScale","卫星地名"],["assistantFontScale","GPT 对话"],
        ["buttonScale","按钮"],["panelScale","浮窗与侧栏"],
        ["spacingScale","内容间距"],["uiScale","整体缩放"],
        ["stationLabelScale","铁路车站名"],["transitLabelScale","地铁与市域站名"],["highlightLabelScale","选中与高亮站名"],["platformLabelScale","站台与出入口"],["stationLabelDensity","总览站名密度"]
      ];
      const presets=[
        ["超小",.85,1,.85,.75,.80,.65,1],["小",.95,1,.95,.85,.90,.80,1],["中",1,1,1,1,1,1,1],
        ["大",1.15,1,1.15,1.10,1.10,1.10,1],["超大",1.30,1,1.30,1.20,1.25,1.20,1],
        ["大字紧凑",1.20,1.25,1.30,.80,.95,.75,1]
      ];
      presets.forEach((row,i)=>row.push(...(i===5?[1.3,1.15,1.35,1.2,1]:[1,1,1,1,1])));
      const actions=make("div"),preview=make("div"),copy=make("div"),level=make("output");
      actions.className="size-presets";actions.setAttribute("role","group");actions.setAttribute("aria-label","尺寸预设");
      preview.className="size-preview";
      copy.append(make("strong","成都西 → 广元"),make("small","08:16  ·  站台 3"));
      const compact=make("button","大字紧凑");
      compact.type="button";compact.className="size-compact";
      compact.onclick=()=>preset(5);
      const reading=make("div");reading.className="size-reading";
      reading.append(make("span","成都"),make("span","GPT · 下一站是广元。"));
      preview.append(copy,make("span","上车"));sizes.append(compact,actions,preview,reading);
      const head=make("div"),fine=make("details");
      head.className="size-actions";fine.className="size-fine";fine.append(make("summary","分别调节"));
      head.append(level);sizes.append(head,fine);
      const stationGroup=make("details");
      stationGroup.append(make("summary","车站名与站区标注"));
      const rows=fields.map(([k,title],index)=>{
        const row=make("div"),label=make("label",title),out=make("output"),slider=make("input");
        row.className="size-row";
        Object.assign(slider,{type:"range",id:"pref-"+k,min:ranges[k][0],max:ranges[k][1],step:.05});
        label.htmlFor=slider.id;out.setAttribute("for",slider.id);
        slider.oninput=()=>{p[k]=Math.round(slider.valueAsNumber*20)/20;sync();applySizing()};
        slider.onchange=()=>{slider.oninput();persist()};
        row.append(label,out);
        button(row,"重置",()=>{p[k]=1;save()});
        row.lastChild.setAttribute("aria-label","重置"+title);
        row.append(slider);
        if(index>=7)stationGroup.append(row);else fine.append(row);
        if(k==="satelliteLabelScale")fine.append(stationGroup);
        return {k,slider,out};
      });
      const info=make("p","每格 5%。卫星地名独立于界面缩放。GPT 对话适用于所有模型。切换预设会重设各项比例，保留左右栏基准宽度。");
      info.className="panel-note";fine.append(info);
      function sync(){
        const selected=presets.findIndex(([, ...values])=>values.every((v,i)=>p[fields[i][0]]===v));
        level.value=selected<0?"自定义":"预设 · "+presets[selected][0];
        compact.setAttribute("aria-pressed",String(selected===5));
        [...actions.children].forEach((el,i)=>el.setAttribute("aria-pressed",String(i===selected)));
        rows.forEach(({k,slider,out})=>{
          out.value=Math.round(p[k]*100)+"%";slider.value=p[k];slider.setAttribute("aria-valuetext",out.value);
        });
      }
      function save(){sync();persist();applySizing()}
      function preset(i){fields.forEach(([k],j)=>{p[k]=presets[i][j+1]});save()}
      presets.slice(0,5).forEach(([name],i)=>button(actions,name,()=>preset(i)));
      button(head,"还原尺寸",()=>preset(2));sync();
      s.prepend(sizes);
      // The local preview opens with the reading preset on first use only.
      if (location.hostname==="127.0.0.1" && new URLSearchParams(location.search).get("sizing")==="compact"
          && !readStored(key,null)) preset(5);
    }
    const ui=section(s,"ui","浮窗与侧栏",false);
    toggle(ui,"panelVisible","桌面打开地图时展开工作区",false);
    select(ui,"panelLayout","左栏布局",{floating:"浮窗",docked:"贴边分屏"});select(ui,"panelSize","左侧浮窗高度",{small:"小",medium:"中",large:"大"});
    range(ui,"panelWidth","左栏宽度",1,false);
    select(ui,"inspectorLayout","右栏布局",{floating:"浮窗",docked:"贴边分屏"});range(ui,"inspectorWidth","右栏宽度",1,false);
    toggle(ui,"statusVisible","在图例中显示地图状态",false);
    select(ui,"assistantPresentation","地图问答位置",{sidebar:"右侧面板",floating:"地图浮窗",window:"独立窗口"});
    // 逐部件透明度占页面大半，收进默认折叠的“高级”；展开状态照旧记在本机。
    const advanced=section(s,"advanced","高级",false);
    advanced.append(surfaces);
    s.append(advanced);
  }
  function openBasemap(){
    setWorkspaceView("layers");
    $("basemapPanel").open=true;
    $("basemapPanel").scrollIntoView({block:"start"});
    $("baseLayer").focus({preventScroll:true});
  }
  const isRecord=value=>value!==null && typeof value==="object" && !Array.isArray(value);
  const nativeFields={
    layers:"categories networks hiddenRoutes forcedCategories forcedNetworks automaticDetail prioritizesUrbanTransit showsNationalMetroOverview showsStations showsStationLayouts showsStationOutlines showsConcourses showsPlatforms showsPassengerPassages showsPlatformNumbers showsStationEntrances showsPassageSigns showsLabels showsMetroColors",
    rendering:"metroWidthScale railwayWidthScale stationRadiusMultiplier depotBrightness railwayPattern viewportBuffer focusColor",
    interface:"uiScale fontScale assistantFontScale satelliteLabelScale stationLabelScale transitLabelScale highlightLabelScale platformLabelScale stationLabelDensity buttonScale panelScale spacingScale panelWidth panelVisible panelSize panelLayout panelBackgroundOpacity inspectorWidth inspectorLayout inspectorBackgroundOpacity surfaceMode surfaceGroupOpacity lineFocusOpacity scaleOpacity zoomOpacity playbackOpacity statusVisible statusX statusY"
  };
  function importedMapSettings(data) {
    if (!isRecord(data) || data.version!==1) throw Error("请选择版本 1 的地图设置 JSON。");
    const visibility=currentLayerVisibility(), currentBase=$("baseLayer").value;
    if (Object.hasOwn(data,"mapPreferences")) {
      const prefs=validated(data.mapPreferences);
      if (!Object.keys(data.mapPreferences).some(k=>Object.hasOwn(defaults,k))) throw Error("文件中没有可识别的地图设置。");
      if (Object.hasOwn(data,"baseLayer") && (typeof data.baseLayer!=="string" || !Object.hasOwn(state.baseLayers,data.baseLayer)))
        throw Error("文件中的网页底图无效，原设置未改动。");
      if (Object.hasOwn(data,"layerVisibility")) {
        const values=data.layerVisibility;
        if (!isRecord(values) || !Object.keys(values).every(k=>Object.hasOwn(visibility,k) && typeof values[k]==="boolean"))
          throw Error("文件中的图层开关无效，原设置未改动。");
        Object.assign(visibility,values);
      }
      return {prefs,visibility,base:data.baseLayer ?? currentBase};
    }

    if (!["map",...Object.keys(nativeFields)].some(k=>Object.hasOwn(data,k))) throw Error("请选择地图设置 JSON。");
    for (const k of ["map",...Object.keys(nativeFields)]) {
      if (Object.hasOwn(data,k) && !isRecord(data[k])) throw Error("原生地图设置的分组格式有误。");
    }
    // Native backups also contain settings for other tools. Only transfer fields with a web counterpart.
    const shared={};
    for (const [section,keys] of Object.entries(nativeFields)) {
      for (const k of keys.split(" ")) if (Object.hasOwn(data[section] || {},k)) shared[k]=data[section][k];
    }
    const opacityNames={topControlsOpacity:"topbarOpacity",attributionOpacity:"creditsOpacity",stationBoardOpacity:"stationDialogOpacity",
      offlineNoticeOpacity:"noticeOpacity",statusBackgroundOpacity:"statusOpacity"};
    for (const [native,web] of Object.entries(opacityNames))
      if (Object.hasOwn(data.interface || {},native)) shared[web]=data.interface[native];
    if (shared.surfaceMode==="textOnly") shared.surfaceMode="text";
    const map=data.map || {};
    for (const k of ["standardBasemapSource","satelliteBasemapSource","customSatelliteTileTemplate"]) {
      if (Object.hasOwn(map,k) && typeof map[k]!=="string") throw Error("原生底图来源格式有误。");
    }
    for (const k of ["basemapDarkness","prefersChineseSatelliteLabels"])
      if (Object.hasOwn(map,k)) shared[k]=map[k];
    if (Object.hasOwn(map,"mode")) {
      if (!["apple","cached","offline"].includes(map.mode)) throw Error("原生地图的数据模式无效。");
      shared.mode=map.mode==="apple"?"online":map.mode;
    }
    let base=currentBase, note="";
    if (Object.hasOwn(map,"basemapStyle")) {
      let candidate;
      if (map.basemapStyle==="standard") {
        const sources=new Map([["versaTiles","versatiles-vector"],["openFreeMap","openfreemap-vector"],["openStreetMap","osm"]]);
        candidate=sources.get(map.standardBasemapSource);
      } else if (map.basemapStyle==="satellite" || map.basemapStyle==="hybrid") {
        const sat=map.satelliteBasemapSource ?? "esri";
        if (sat==="esri" || (sat==="custom" && typeof map.customSatelliteTileTemplate==="string" &&
            map.customSatelliteTileTemplate.trim()==="https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"))
          candidate="esri-"+map.basemapStyle;
      } else throw Error("原生底图类型无效。");
      if (candidate) base=candidate;
      else note="此原生底图在网页上不可用，已保留当前底图。";
    }
    if (!Object.keys(shared).length && !Object.hasOwn(map,"basemapStyle")) throw Error("文件中没有可识别的地图设置。");
    return {prefs:validated({...p,...shared}),visibility,base,note};
  }
  function setup(){
    controls();apply(false);
    MapWindows.attachMap(state.map);
    const legend=$("speedLegend");
    for (const key of ["speed350","speed300","speed250","speed200","speed160","below160","unknown"]) {
      const [name,color]=categories[key], row=make("span"), line=make("i");
      line.className="legend-line";line.style.borderColor=color;
      row.append(line,document.createTextNode(name));legend.append(row);
    }
    $("goToBasemap").onclick=openBasemap;
    $("darkStreetPreset").onclick=()=>{
      p.mapAppearance="dark";p.basemapDarkness=0;persist();
      setBaseLayer("versatiles-vector");controls();apply(false);
    };
    $("exportMapSettings").onclick=()=>downloadFile("铁道漫游-地图设置.json",new Blob([JSON.stringify({
      version:1,mapPreferences:p,baseLayer:$("baseLayer").value,layerVisibility:currentLayerVisibility()
    },null,2)],{type:"application/json"}));
    $("importMapSettings").onchange=async e=>{
      const file=e.target.files[0];e.target.value="";if(!file)return;
      try {
        if(file.size>1048576)throw Error("设置文件上限为 1 MB。");
        const next=importedMapSettings(JSON.parse(await file.text()));
        p=next.prefs;setLayerVisibility(next.visibility);$("baseLayer").value=next.base;
        persist();controls();apply();showToast("地图设置已导入。"+(next.note || ""));
      }catch(error){showToast(error instanceof SyntaxError?"设置文件的 JSON 格式有误。":error.message);}
    };
  }
  return {get value(){return p;},categories,visible,classify,restore,setup,routeList,visibleRoute,routeKey,indexRoutes,change,apply,paintSurface};
})();

// Fold only the presentation. The app owns actual closure, selection and playback.
const MapWindows = (() => {
  const folded = new Map();
  const buttonFor = el => el.querySelector("[data-fold]");
  function updateShelf() {
    const shelf=$("uiShelf"), items=$("uiShelfItems"), toggle=$("toggleShelf");
    shelf.hidden=!folded.size;
    if (shelf.hidden) items.hidden=false;
    toggle.textContent=items.hidden ? `展开 (${folded.size})` : "−";
    toggle.title=items.hidden ? `展开恢复架（${folded.size} 项）` : "收起恢复架";
    toggle.setAttribute("aria-label",toggle.title);
    toggle.setAttribute("aria-expanded",String(!items.hidden));
  }
  function adjustTopbar(el, foldedState) {
    if (el.id !== "mapTopbar") return;
    if (foldedState) document.documentElement.style.setProperty("--bar-height", "0px");
    else document.documentElement.style.removeProperty("--bar-height");
  }
  function forget(el) {
    const chip=folded.get(el);
    if (!chip) return;
    folded.delete(el);chip.remove();
    el.removeAttribute("data-ui-folded");
    adjustTopbar(el, false);
    buttonFor(el)?.setAttribute("aria-expanded","true");
    updateShelf();
  }
  function expand(el) {
    forget(el);
    if (el.id==="mapStatus") el.dataset.uiRecalled="";
    if (el instanceof HTMLDialogElement && !el.open) el.showModal();
    buttonFor(el)?.focus({preventScroll:true});
  }
  function fold(el, quiet = false) {
    if (folded.has(el)) return;
    const name=el.dataset.windowName, chip=document.createElement("button");
    chip.type="button";chip.textContent=name;
    chip.className="ui-restore";
    chip.setAttribute("aria-label","展开"+name);
    chip.setAttribute("aria-controls",el.id);
    chip.setAttribute("aria-expanded","false");
    chip.onclick=()=>expand(el);
    folded.set(el,chip);
    $("uiShelfItems").append(chip);
    buttonFor(el).setAttribute("aria-expanded","false");
    el.setAttribute("data-ui-folded","");
    adjustTopbar(el, true);
    // Closing the native top layer releases its backdrop and focus trap; form values stay in the DOM.
    if (el instanceof HTMLDialogElement) el.close();
    updateShelf();
    // 启动时收起默认项不抢焦点，避免打开页面就滚动到恢复架。
    if (quiet) return;
    if ($("uiShelfItems").hidden) $("toggleShelf").focus({preventScroll:true});
    else {
      chip.focus({preventScroll:true});
      chip.scrollIntoView({block:"nearest",inline:"nearest"});
    }
  }
  function bind(el) {
    const button=buttonFor(el);
    button.type="button";
    button.setAttribute("aria-controls",el.id);
    button.setAttribute("aria-expanded","true");
    button.title="收起"+el.dataset.windowName;
    button.setAttribute("aria-label",button.title);
    button.onclick=event=>{event.preventDefault();event.stopPropagation();fold(el);};
  }
  function setup() {
    for (const el of document.querySelectorAll("[data-window-name]")) bind(el);
    $("toggleShelf").onclick=()=>{const items=$("uiShelfItems");items.hidden=!items.hidden;updateShelf();};
    $("mapLegendDetails").addEventListener("toggle",()=>delete $("mapStatus").dataset.uiRecalled);
    const transientHidden = el => {
      if (el.classList.contains("map-notice-window")) return el.querySelector("p")?.hidden ?? true;
      if (el.id === "appToastWindow") return $("appToast")?.hidden ?? true;
      return false;
    };
    // Discard a restore chip if the app closes or reopens the underlying surface.
    const observer=new MutationObserver(()=>{
      for (const el of folded.keys()) {
        if (el.hidden || el.matches("dialog[open]") ||
            transientHidden(el) ||
            (el.id==="workspacePanel" && !el.closest(".workspace-open"))) forget(el);
      }
    });
    const observe=(el,attr)=>observer.observe(el,{attributes:true,attributeFilter:[attr]});
    for (const el of document.querySelectorAll("[data-window-name]")) {
      observe(el,el instanceof HTMLDialogElement ? "open" : "hidden");
      if (el.classList.contains("map-notice-window")) observe(el.querySelector("p"),"hidden");
      if (el.id === "appToastWindow") observe($("appToast"),"hidden");
    }
    observe(document.querySelector(".app-shell"),"class");
    for (const id of ["toggleWorkspace","toggleInfo","toggleAssistant"]) {
      const trigger=$(id), el=$(trigger.getAttribute("aria-controls"));
      trigger.addEventListener("click",event=>{
        if (!folded.has(el)) return;
        event.stopImmediatePropagation();expand(el);
      },true);
    }
  }
  function addFoldButton(el, id, title, surface) {
    el.id=id;el.dataset.windowName=title;
    el.dataset.uiSurface=surface;
    AtlasPrefs.paintSurface(el);
    const button=document.createElement("button");
    button.className="collapse-button";button.dataset.fold="";button.textContent=surface==="zoom" ? "收起" : "−";
    el.append(button);bind(el);
  }
  function addCoordinates(map) {
    const control=L.control({position:"bottomleft"});
    const lon=document.createElement("span"), lat=document.createElement("span");
    const update=()=>{
      const center=map.getCenter().wrap();
      const longitude=`${Math.abs(center.lng).toFixed(4)}°${center.lng<0?"W":"E"}`;
      const latitude=`${Math.abs(center.lat).toFixed(4)}°${center.lat<0?"S":"N"}`;
      if (lon.textContent!==longitude) lon.textContent=longitude;
      if (lat.textContent!==latitude) lat.textContent=latitude;
    };
    control.onAdd=()=>{
      const el=document.createElement("div"), readout=document.createElement("span");
      el.title="地图中心经纬度";
      el.setAttribute("role","group");el.setAttribute("aria-label",el.title);
      readout.className="map-coordinate-value";
      readout.append(lon," ",lat);el.append(readout);
      addFoldButton(el,"mapCoordinates","中心经纬度","coordinates");
      // Fable P1：中心经纬度默认收起到恢复架，用时再点开。
      fold(el, true);
      L.DomEvent.disableClickPropagation(el);
      map.whenReady(update);
      map.on("move",update);
      return el;
    };
    control.onRemove=()=>map.off("move",update);
    control.addTo(map);
  }
  function attachMap(map) {
    const zoom=map.zoomControl?.getContainer();
    if (zoom) addFoldButton(zoom,"mapZoomTools","缩放控件","zoom");
    const scale=map.getContainer().querySelector(".leaflet-control-scale");
    if (scale) {
      addFoldButton(scale,"mapScale","比例尺","scale");
      L.DomEvent.disableClickPropagation(scale);
    }
    addCoordinates(map);
    let popupId=0;
    map.on("popupopen",({popup})=>{
      const el=popup.getElement();
      if (!buttonFor(el)) addFoldButton(el,"mapPopup"+(++popupId),"地点资料","info");
      else AtlasPrefs.paintSurface(el);
    });
    map.on("popupclose",({popup})=>forget(popup.getElement()));
    // Docked panels and the restore shelf change the actual map viewport size.
    // Painting a slider has no effect on this observer.
    if (typeof ResizeObserver==="function") {
      const observer=new ResizeObserver(()=>map.invalidateSize({pan:false,debounceMoveend:true}));
      observer.observe(map.getContainer());
      const shelfSize=new ResizeObserver(()=>{
        document.body.style.setProperty("--ui-shelf-height",$("uiShelf").offsetHeight+"px");
      });
      shelfSize.observe($("uiShelf"));
      map.once("unload",()=>{observer.disconnect();shelfSize.disconnect();});
    }
  }
  return {setup,attachMap,addFoldButton,forget};
})();
