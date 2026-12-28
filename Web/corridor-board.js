// Station departures for the dated international examples. Keep the index
// separate from the heavier route geometry and existing live providers.
const CorridorBoard=(()=>{
  let api,opening,loader,revision=0,queryTask,redrawPicker;
  const online=()=>AtlasPrefs.value.mode==="online";
  const make=(tag,text="",css="")=>{
    const e=document.createElement(tag);if(css)e.className=css;if(text)e.textContent=text;return e;
  };
  function button(text,action,css=""){
    const b=make("button",text,css);b.type="button";b.onclick=action;return b;
  }
  const duration=m=>(m>=60?Math.floor(m/60)+" 小时 ":"")+(m%60?m%60+" 分":"");
  const when=(v,start)=>v.slice(0,10)===start?v.slice(11):v.slice(5).replace("-","/");
  const finalText=r=>r.beyond?"本段至"+r.to+" · 原车往"+r.beyond:"往"+r.to;
  async function load(){
    if(api)return api;
    if(!opening)opening=CorridorLoader.open().then(data=>{
      loader=data;api=loader.api;
      if($("stationSearch")?.value)refreshStationList();
      return api;
    }).catch(e=>{opening=null;throw e});
    return opening;
  }
  function search(text){
    if(!text.trim()||(text.trim().length===1&&!/\p{Script=Han}/u.test(text)))return [];
    if(!api){load().catch(()=>{});return []}
    return api.search(text).map(p=>({...p,world:true}));
  }
  function open(code,trip){
    const pin=api.pins.find(v=>v.code===code);
    if(!pin)return;
    const ll=L.latLng(pin.lat,pin.lon);
    cancel();
    if($("intlRoutes").open||state.workspaceView==="stations")setWorkspaceOpen(false);
    state.map.setView(ll,14,{animate:false});
    RailMapLayers.inspect(pin.name,{railway:"station","atlas:providerID":pin.id,
      "atlas:source":pin.provider,"atlas:osm":pin.osm,
      "atlas:sampleTrain":trip?.train||"","atlas:sampleDate":trip?.day||""},true,ll);
    const pane=$("infoContent").querySelector(".station-operations");if(pane)pane.open=true;
  }
  function setup(){
    const picker=$("intlRoutes");
    if(!picker)return;
    window.addEventListener("atlas-network-mode",()=>{
      if(!online())cancel();
      const btn=document.querySelector("#intlChoices .intl-save");
      if(btn)btn.hidden=!online();
    });
    picker.ontoggle=async()=>{
      if(!picker.open||picker.dataset.ready||picker.dataset.loading)return;
      const host=$("intlChoices");host.textContent="正在读取车次…";picker.dataset.loading="1";
      try{
        const a=await load(),countries=make("select"),query=make("input"),list=make("div","","intl-list");
        countries.setAttribute("aria-label","沿线国家");
        countries.add(new Option("全部国家",""));
        for(const [k,name] of Object.entries(a.countries))countries.add(new Option(name,k));
        query.type="search";query.placeholder="车次、站名或线路";query.setAttribute("aria-label",query.placeholder);
        function draw(){
          list.replaceChildren();
          const rows=api.entries.filter(r=>(!countries.value||r.codes.includes(countries.value))&&api.match(r.id,query.value));
          if(!rows.length)list.append(make("small","未收录这条线路，试试其他国家或站名。"));
          for(const row of rows){
            const el=button("",()=>open(row.fromKey,row),"intl-choice");
            const routeName=make("span");
            routeName.append(make("span",row.head),document.createTextNode(" → "),make("span",row.to));
            el.append(make("strong",row.train),routeName,
              make("small",(row.beyond?"区间示例 · ":"")+row.countries+" · "+row.calls.length+" 站"));
            list.append(el);
          }
        }
        const inputs=make("div","","intl-filter");inputs.append(countries,query);
        countries.onchange=query.oninput=draw;
        redrawPicker=draw;
        host.replaceChildren(inputs,list);
        if("serviceWorker" in navigator&&!loader.direct){
          const initial="离线保存全部 "+loader.lineCount+" 条线路 · "+Math.ceil(loader.size/1024)+" KiB";
          const save=button(initial,async()=>{
            if(!online())return;
            save.disabled=true;
            try{
              if(!navigator.serviceWorker.controller)throw Error("离线功能还未就绪，请稍后再试。");
              await loader.offline(n=>{
                if(!online())throw Error("已暂停下载，恢复在线模式后可继续。");
                save.textContent="正在保存 "+n+" / "+loader.lineCount;
              });
              const shell=await caches.open("railway-atlas-detail-0.7.0");
              for(const [line,spec]of Object.entries(loader.seed.trackFiles)){
                if(!online())throw Error("已切换为离线模式");
                const url=new URL("./station-directory/major/corridors/tracks/"+line+"-"+spec.sha256.slice(0,16)+".json",document.baseURI);
                if(!await shell.match(url)){
                  const r=await fetch(url,{cache:"reload"});
                  if(!r.ok||!await shell.match(url))throw Error("无法保存全部轨道，请检查可用空间后重试。");
                }
              }
              save.textContent=loader.lineCount+" 条线路已保存，可离线播放";
            }catch(e){save.disabled=false;save.textContent="重试 · "+initial;showToast(e.message)}
          },"intl-save");
          save.hidden=!online();host.append(save);
        }
        picker.dataset.ready="1";draw();
      }catch{host.textContent="暂未取得国际列车资料，收起后重新打开可重试。"}
      finally{delete picker.dataset.loading}
    };
  }
  function relevant(p){
    return p.pid?.startsWith("sample:") || (!p.pid&&p.lat>=36&&p.lat<=61&&p.lon>=26&&p.lon<=79);
  }
  // Render the verified station coordinates even when online rail tiles are
  // unavailable. Do not fetch a timetable for unrelated areas or hide the
  // map's own selected ride markers underneath a second marker.
  const markers=new Map();
  let viewportRequest=0;
  async function refreshPins(){
    const token=++viewportRequest,map=state.map;
    if(!map)return;
    const z=map.getZoom(),bounds=map.getBounds().pad(.1),prefs=AtlasPrefs.value;
    const allowed=z>=8&&$("showRail").checked&&prefs.mode!=="offline"&&
      !map.getContainer().classList.contains("atlas-history-map")&&
      AtlasPrefs.visible(AtlasPrefs.classify({railway:"station",train:"yes"}),z,{station:true})&&
      bounds.intersects([[36,26],[61,79]]);
    const remove=id=>{markers.get(id).remove();markers.delete(id)};
    for(const [id,m] of markers)if(!allowed||!bounds.contains(m.getLatLng()))remove(id);
    if(!allowed)return;
    let a;
    try{a=await load()}catch{return}
    if(token!==viewportRequest)return;
    const active=new Set(state.playbackVisible?state.route?.stops?.map(s=>s.stationKey):[]);
    for(const pin of a.pins){
      if(active.has(pin.code)){
        if(markers.has(pin.id))remove(pin.id);
        continue;
      }
      const ll=L.latLng(pin.lat,pin.lon);
      if(!bounds.contains(ll))continue;
      const radius=Math.max(3,Math.min(6,(z>=11?4:3)*prefs.stationRadiusMultiplier));
      if(markers.has(pin.id)){
        const prior=markers.get(pin.id);
        if(prior.getRadius()!==radius)prior.setRadius(radius);
        continue;
      }
      const mark=L.circleMarker(ll,{radius,weight:1.75,color:"#076455",fillColor:"#fffef2",fillOpacity:1,
        className:"intl-station-pin",bubblingMouseEvents:false});
      StationLabels.bind(mark,pin.name,{id:pin.osm,important:true,minZoom:9,open:()=>{
        cancel();
        RailMapLayers.inspect(pin.local,{name:pin.local,railway:"station",train:"yes",
          "name:zh":pin.name,"name:en":pin.english,"atlas:osm":pin.osm},true,ll);
        const pane=$("infoContent").querySelector(".station-operations");if(pane)pane.open=true;
      }});
      markers.set(pin.id,mark);mark.addTo(map);
    }
  }
  function cancel(){revision++;queryTask?.abort();queryTask=null}
  async function mount(p,container,signal,active,card){
    if(!relevant(p))return;
    try{
      let a=await load();if(!active())return;
      const code=a.identify(p);if(!code)return;
      const picked=p.sample;
      const body=container.parentElement;
      if(body?.classList.contains("operations-body")&&!body.querySelector(".more-network")){
        const more=make("details","","more-network");
        more.append(make("summary","其他线路与数据来源"));
        while(container.nextElementSibling)more.append(container.nextElementSibling);
        body.append(more);
      }
      let board=a.board(code);const dates=make("select"), search=make("input"), tools=make("div","","departure-tools intl-tools");
      const header=make("h4","国际列车","departure-heading"),caption=make("div","","departure-meta");
      header.append(make("span",board.country+" · "+board.zone));
      caption.append(make("span",board.english+" · 计划时刻"));
      const datesWithDepartures=board.dates.filter(day=>board.rows.some(r=>r.date===day&&!r.terminal));
      for(const d of board.dates)dates.add(new Option(d,d));
      dates.value=board.dates.includes(picked?.date)?picked.date:datesWithDepartures[0]||board.dates[0];
      dates.setAttribute("aria-label","快照日期");search.type="search";search.placeholder="车次或目的地";search.setAttribute("aria-label","国际列车筛选");
      search.value=picked?.train||"";
      const output=make("div","","departure-list"), footer=make("small","哈铁计划时刻 · OSM 参考轨道，非实时定位","intl-note");
      tools.append(dates,search);container.classList.add("intl-board");
      const check=make("details","","intl-lookup"), form=make("div","","intl-query");
      const train=make("select"),day=make("input"),notice=make("small","","intl-result");
      const source=make("a","查看哈铁始发站原表 ↗");
      day.type="date";day.setAttribute("aria-label","要查的本站上车日期");
      train.setAttribute("aria-label","要查的车次");
      source.target="_blank";source.rel="noopener noreferrer";
      notice.setAttribute("role","status");
      const options=new Map(board.rows.filter(v=>!v.terminal).map(v=>[v.train,v]));
      for(const [no,r]of options)train.add(new Option(no+" → "+r.to,no));
      const run=button(loader.direct?"查哈铁计划":"查日期包",lookup,"intl-check");
      function setDefault(){
        const rows=board.rows.filter(r=>r.date===dates.value&&!r.terminal&&a.match(r.id,search.value));
        if(rows[0])train.value=rows[0].train;
        day.value=dates.value;resetLookup();
      }
      function displayMode(){
        run.disabled=!online()||!train.value||!CorridorDates.valid(day.value);
        run.textContent=!online()?"联网后可查":loader.direct?"查哈铁计划":"查日期包";
        guidance.textContent=loader.direct?"按本站铁路日期查询。只向哈铁发送公开站码、车次和日期时刻。":
          "查询日期包，或打开始发站原表核对。";
        source.hidden=run.disabled;
        const tip="当前只用本机资料，可直接选择已保存的上车日期。";
        if(!online())notice.textContent=tip;else if(notice.textContent===tip)notice.textContent="";
      }
      window.addEventListener("atlas-network-mode",()=>{if(!queryTask||!online()){displayMode();if(!run.disabled)source.href=CorridorDates.source(loader.seed,train.value,code,day.value)}},{signal});
      function resetLookup(){
        cancel();notice.textContent="";displayMode();

        if(!run.disabled)source.href=CorridorDates.source(loader.seed,train.value,code,day.value);
      }
      day.oninput=train.onchange=resetLookup;
      check.ontoggle=()=>{if(!check.open)resetLookup()};
      const guidance=make("small","");
      check.append(make("summary","查其他上车日期"),form,guidance,source);
      form.append(train,day,run);
      async function lookup(){
        resetLookup();if(run.disabled)return;
        const token=revision,request=new AbortController(),no=train.value,wanted=day.value;
        queryTask=request;run.disabled=true;
        const current=()=>online()&&!request.signal.aborted&&!signal.aborted&&active()&&token===revision&&container.isConnected;
        const abort=()=>request.abort();
        signal.addEventListener("abort",abort,{once:true});
        const known=board.rows.find(r=>!r.terminal&&r.train===no&&r.date===wanted);
        function select(){
          a=api;board=a.board(code);
          dates.replaceChildren(...board.dates.map(d=>new Option(d,d)));
          dates.value=wanted;search.value=no;draw();
        }
        try{
          const record=await loader.lookup(no,code,wanted,request.signal,msg=>{if(current())notice.textContent=msg});
          if(!current())return;
          const stored=record?loader.keep(record):true;
          api=loader.api;redrawPicker?.();select();
          notice.textContent=(record?(loader.direct?"哈铁站牌 · ":"日期包 · ")+record.checked+" 核对":"已载入本机计划")+" · "+no+" · "+wanted+
            (stored?"":" · 仅本次有效，本机存储不可用");
        }catch(e){
          if(!current())return;
          if(known)select();
          notice.textContent=(e.name==="Error"?e.message:"联网查询失败，请稍后重试。")+
            (known?" 仍显示所选日期已保存的计划。":" 原来的日期和行程已保留。");
        }finally{
          signal.removeEventListener("abort",abort);
          if(queryTask===request)queryTask=null;
          if(container.isConnected&&!queryTask)displayMode();
        }
      }
      container.replaceChildren(header,caption,tools);
      if(options.size)check.append(notice);
      if(!loader.extended)container.append(make("small","补充日期未加载，仍可使用基础计划。"));
      container.append(output);
      if(options.size)container.append(check);
      container.append(footer);
      function draw(){
        cancel();output.replaceChildren();setDefault();
        const rows=board.rows.filter(r=>r.date===dates.value&&a.match(r.id,search.value));
        if(!rows.length)output.append(make("small","此快照没有匹配车次，换个日期或清除筛选。","departure-count"));
        for(const r of rows){
          const last=r.calls.at(-1), item=card({when:r.date+" "+r.when,service:r.train,
            to:r.terminal?"":r.to,badge:r.terminal?(r.beyond?"区间止点":"到达"):(r.beyond?"区间示例":"计划"),
            operator:"",detail:"计划",note:r.terminal?"始发于"+r.head:
            when(last.arrival,r.date)+" 到 · "+duration(r.remaining)});
          item.dataset.sampleId=r.id;
          item.dataset.kind=r.terminal?"arrival":"departure";
          item.querySelector(".departure-destination").textContent=r.terminal?"从"+r.head+"到达":finalText(r);
          const details=make("details","","intl-calls");
          details.append(make("summary",r.calls.length+" 站 · 经停时刻与来源"));
          for(const [i,c] of r.calls.entries()){
            const el=button("",()=>openCall(c,r),"intl-call");
            const local=[c.arrival&&when(c.arrival,r.day)+" 到",c.departure&&when(c.departure,r.day)+" 开"].filter(Boolean);
            el.append(make("span",c.name),make("small",local.join(" / ")+(r.line==="bishkek"?" · "+c.zone:"")));
            if(i===r.index)el.setAttribute("aria-current","true");
            details.append(el);
          }
          if(r.operator){
            const carrier=make("small","承运方 · "+r.operator);
            globalThis.OperatorMarks?.mark(carrier,r.operator);
            details.append(carrier);
          }
          details.append(make("small",r.day+" 始发 · "+r.checked+" 核对 · 仅显示有时刻的站点。"+(r.untimed.length?"未填时刻的边境记录不作上车站。":"")));
          const source=make("a","查哈铁始发站原表 ↗");source.href=r.url;source.target="_blank";source.rel="noreferrer noopener";
          details.append(source);item.append(details);
          if(!r.terminal){
            const to=make("select");to.setAttribute("aria-label","下车站");to.className="intl-destination";
            for(let j=r.index+1;j<r.calls.length;j++){
              const c=r.calls[j];to.add(new Option("到 "+c.name+" · "+when(c.arrival,r.date),j));
            }
            to.value=String(r.calls.length-1);
            const go=button("从本站开始沿线旅行",async()=>{
              const serial=++revision,journey=++journeyRequest;
              const end=Number(to.value),selected=dates.value;
              const current=()=>!signal.aborted&&active()&&serial===revision&&journey===journeyRequest&&item.isConnected&&dates.value===selected&&Number(to.value)===end;
              go.disabled=true;go.textContent="正在校验轨道…";
              try{
                const shape=await loader.geometry(r.line);
                if(!current())return;
                const route=a.journey(shape,r.id,code,selected,r.index,end);
                if(!current())return;
                displayTimetableJourney(route);startPlayback();
                $("playbackTrain").title=r.train+" · 计划模拟 · "+route.clockLabel+" 上车站时钟";
              }catch(e){if(current())showToast(e.name==="Error"?e.message:"这条轨道还未保存，请联网加载一次。")}
              finally{go.disabled=false;go.textContent="从本站开始沿线旅行"}
            },"intl-play");
            const note=item.querySelector(".departure-annotation");
            const destination=item.querySelector(".departure-destination");
            to.onchange=()=>{
              cancel();
              const j=Number(to.value),end=r.calls[j],isEnd=j===r.calls.length-1;
              destination.textContent=isEnd?finalText(r):"本段至"+end.name+" · 原车往"+(r.beyond||r.to);
              const parse=c=>Date.parse(c.replace(" ","T")+":00Z")/60000;
              const mins=parse(end.arrival)-parse(r.calls[r.index].departure) +
                60*(Number(r.clock.slice(3))-Number(end.zone.slice(3)));
              if(note)note.textContent=[when(end.arrival,r.date)+" 到 · "+duration(mins)].filter(Boolean).join(" · ");
            };item.append(to,go);
            if(r.line==="bishkek")item.append(make("small","站牌时钟在土西铁路站改为 UTC+5，奥伦堡起改为 UTC+3。播放统一用上车站时钟。","intl-warning"));
          }else if(r.index>0){
            item.append(button("去始发站查看这趟车",()=>open(r.fromKey,r)));
          }
          output.append(item);
        }
      }
      function openCall(c,r){
        const day=(c.departure||c.arrival).slice(0,10);
        open(c.key,{train:r.train,day});
      }
      dates.onchange=draw;search.oninput=draw;draw();
    }catch(e){if(active())container.textContent="国际列车时刻读取失败，可刷新重试。"}
  }
  return {setup,search,open,mount,cancel,relevant,refreshPins};
})();
