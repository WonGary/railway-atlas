const StationPanel = (() => {
  let nationalIndex, lastLibrary, localIndex;
  if (typeof window !== "undefined") window.addEventListener("atlas-directory",()=>{nationalIndex = null;});
  const node = (tag,text,cls) => {
    const el=document.createElement(tag);
    if (text != null) el.textContent=text;
    if (cls) el.className=cls;
    return el;
  };
  function link(title,href) {
    const el=node("a",title);
    el.href=href; el.target="_blank"; el.rel="noopener noreferrer";
    return el;
  }
  function button(text,action) {
    const el=node("button",text);
    el.type="button"; el.onclick=action;
    return el;
  }
  function disclosure(parent,label,draw) {
    const box=node("details"), summary=node("summary",label);
    box.append(summary); parent.append(box);
    box.ontoggle=()=>{
      if (!box.open || box.children.length>1) return;
      const body=node("div"); box.append(body); draw(body);
    };
    return box;
  }
  const geo="http://cnrail.geogv.org/zhcn/";
  function mount(root, rawName, options={}) {
    root.classList.add("station-directory");
    nationalIndex ||= StationCatalog.national(globalThis.atlasRailDirectory);
    const station=StationCatalog.resolve(rawName,nationalIndex);
    const base=nationalIndex, original=globalThis.atlasGeoGV?.stations[station];
    const source = node("select");
    source.setAttribute("aria-label","站表来源");
    const nationwide=new Option("全国铁路时刻与线路","national");
    source.add(nationwide);
    if (options.library) {
      if (lastLibrary!==options.library) { localIndex=StationCatalog.local(options.library); lastLibrary=options.library; }
      source.add(new Option("本机时刻库与列车径路","local"));
      if (localIndex.stations.has(StationCatalog.resolve(rawName,localIndex))) source.value="local";
    }
    if (original) source.add(new Option("中国铁路地图原站快照","original"));
    const local=options.library ? localIndex : null;
    const date=node("input"); date.type="date";
    date.value=options.date || new Intl.DateTimeFormat("sv-SE",{timeZone:"Asia/Shanghai"}).format(new Date());
    const dateLabel=node("label","本站日期 "); dateLabel.append(date);
    const controls=node("div",null,"directory-controls"); controls.append(source,dateLabel);
    const content=node("div"), credits=node("details");
    credits.append(node("summary","资料来源与日期"));
    const notes=node("p",`全国铁路快照 ${base.edition}，按本站日期查询。时刻为排图，出行前请核对 12306。`);
    notes.append(" ",link("Jeremy Gao · CC BY 4.0","https://github.com/wensimehrp/chinese-railway-gtfs"),
      " · ",link("OpenStreetMap 贡献者","https://www.openstreetmap.org/copyright"));
    const note2=node("p","中国铁路地图 · Kejing Peng。线路图和班表分别保留原站的站序及更新日期。");
    note2.append(" ",link("中国铁路地图",original ? geo+"geo/"+original.id : geo),
      " · ",link("CC BY-SA 4.0","https://creativecommons.org/licenses/by-sa/4.0/"));
    credits.append(notes,note2);
    root.replaceChildren(controls,content,credits);

    function current() { return source.value==="local" ? local : base; }
    function trainDetail(panel, data, origin, callIndex) {
      const labels = StationCatalog.stopLabels(data.stops.map(s => s[0]));
      panel.append(node("p",`${data.number}　${StationCatalog.stationKey(data.stops[0][0])} → ${StationCatalog.stationKey(data.stops.at(-1)[0])} · ${data.stops.length} 次停站`));
      if (options.trainAction && origin) {
        const last = data.stops.length - 1;
        const progress=node("small");progress.setAttribute("role","status");
        progress.dataset.rideStatus="";progress.hidden=true;
        function action(title,mode,start,end){
          const control=button(title,async()=>{
            const buttons=panel.querySelectorAll("button[data-ride-action]");
            buttons.forEach(b=>b.disabled=true);
            progress.hidden=false;progress.textContent="正在核对时刻与径路…";
            try{
              const result=await options.trainAction(data,origin,mode,station,start,end());
              progress.textContent=typeof result==="string"?result:"";
              progress.hidden=!progress.textContent;
            }catch(e){progress.textContent=e.message||"无法读取径路，请重试。";}
            finally{buttons.forEach(b=>b.disabled=false)}
          });
          control.dataset.rideAction=mode;
          return control;
        }
        if (Number.isInteger(callIndex) && callIndex >= 0 && callIndex < last && data.stops[callIndex][2] != null) {
          const end = node("select");
          end.setAttribute("aria-label","下车站");
          for (let i = callIndex + 1; i <= last; i++) {
            const [name, arrival] = data.stops[i];
            if (arrival == null) continue;
            const label = labels[i] === StationCatalog.stationKey(name) ? labels[i] : `${labels[i]} ${StationCatalog.clock(arrival)} 到`;
            end.add(new Option(label, String(i)));
          }
          end.value = String(last);
          const label = node("label","下车站 ");
          label.append(end);
          panel.append(label, action("从本站上车","journey",callIndex,()=>Number(end.value)),
            action("制作路线明信片","postcard",callIndex,()=>Number(end.value)));
        }
        panel.append(action("看列车全程","journey",0,()=>last),progress);
      }
      if (origin) panel.append(node("small",`始发日期 ${origin}，跨日停站以 +1日、+2日 标注。`));
      const list=node("ol",null,"rail-sequence");
      for (const [i,[name,a,b]] of data.stops.entries()) {
        const row=node("li");
        if (Number.isInteger(callIndex) ? i === callIndex : StationCatalog.stationKey(name) === station) row.className="here";
        row.append(node("span",labels[i]),node("small",`${i ? StationCatalog.clock(a) : "始发"} / ${i+1<data.stops.length ? StationCatalog.clock(b) : "终到"}`));
        list.append(row);
      }
      panel.append(list);
      let plan=data.plan;
      // A schedule can use the imported routing only when every stop and both clocks agree.
      if (!plan && local && options.library) {
        const same=(options.library.servicesByTrain.get(data.number) || []).filter(row=>
          RailLibrary.runsOn(row,origin) && row.stops.length===data.stops.length &&
          row.stops.every((s,i)=>RailLibrary.stationKey(s.station)===RailLibrary.stationKey(data.stops[i][0]) && (s.arrival??null)===(data.stops[i][1]??null) &&
            (s.departure??null)===(data.stops[i][2]??null)));
        if (same.length===1) plan=same[0].routing || RailLibrary.plan(same[0],options.library);
      }
      if (plan?.edges?.length) {
        const spans=[];
        plan.edges.forEach((edge,i)=>{
          if (!spans.length || spans.at(-1).line!==edge.lineName) spans.push({line:edge.lineName,start:i,end:i+1});
          else spans.at(-1).end=i+1;
        });
        disclosure(panel,`经由 ${spans.length} 段线路 · ${plan.nodes.length} 个站所`, body=>{
          for (const span of spans) {
            body.append(node("strong",`${span.line}　${plan.nodes[span.start].station} → ${plan.nodes[span.end].station}`));
            body.append(node("p",plan.nodes.slice(span.start,span.end+1).map(s=>s.station).join(" → ")));
          }
        });
      } else panel.append(node("small","这份时刻资料未列出该车次的经由线路。"));
      const primary=data.number.split("/")[0];
      if (/^[A-Z0-9]+$/.test(primary)) panel.append(link("在中国铁路地图核对车次",geo+"route/"+encodeURIComponent("CN/"+primary)));
    }
    function group(key,title,open) {
      const box=node("details"), head=node("summary",title), body=node("div");
      box.dataset.directoryGroup=key; box.open=open;
      box.append(head,body); content.append(box);
      if (key==="lines") box.ontoggle=()=>{
        if (!box.open) for (const item of body.querySelectorAll("details[open]")) item.open=false;
      };
      return {box,head,body};
    }
    function draw() {
      const open = new Set(Array.from(content.querySelectorAll("[data-directory-group][open]"), el=>el.dataset.directoryGroup));
      if (content.children.length) options.endLine?.();
      content.replaceChildren();
      const isOriginal=source.value==="original", catalog=current(), name=StationCatalog.resolve(rawName,catalog);
      dateLabel.hidden=isOriginal;
      const lines=isOriginal ? original.lines.map(([title,id])=>({title,stops:globalThis.atlasGeoGV.lines[id] || [],id})) :
        catalog.lines.get(name) || [];
      const lineGroup=group("lines",`途经线路 · ${lines.length}`,open.has("lines")), section=lineGroup.body;
      for (const line of lines) {
        const names=line.stops.map(s=>s[0]);
        let points;
        const positions=()=>points ??= names.map(n=>[n,options.coordinate?.(n)]).filter(([,p])=>p && Math.abs(p[0])>1 && Math.abs(p[1])>1);
        const box=disclosure(section,`${line.title} · ${line.stops.length} 个站所`, body=>{
          if (line.stops.length) body.append(node("p",`${line.stops[0][0]} → ${line.stops.at(-1)[0]}`));
          if (line.id) body.append(link("原站全线图",geo+"rail/"+line.id));
          if (options.locate && names.length)
            body.append(button(`地图查看全线（${names.length} 个站所）`,()=>options.locate(positions(),line.title,names,true,date.value)));
          const list=node("ol",null,"rail-sequence");
          line.stops.forEach(([n,km,note])=>{
            const row=node("li"); if (n===name) row.className="here";
            row.append(node("span",n),node("small",[km==null || km==="" ? "" : `${km}${Number.isFinite(Number(km)) ? " km" : ""}`,note].filter(Boolean).join(" · "))); list.append(row);
          });
          body.append(list);
        });
        box.addEventListener("toggle",()=>{
          if(!root.isConnected || !content.contains(box)) return;
          if(box.open) {
            if (!lineGroup.box.open) { box.open=false; return; }
            for(const other of section.querySelectorAll("details[open]")) if(other!==box) other.open=false;
            options.locate?.(positions(),line.title,names,true,date.value);
          } else options.endLine?.(line.title);
        });
      }
      if (!lines.length) section.append(node("small","这份资料未收录本站所属线路。"));
      const filter=node("input");
      filter.type="search"; filter.placeholder="查车次、始发站或终到站"; filter.setAttribute("aria-label",filter.placeholder);
      let rows;
      if (isOriginal) {
        rows=original.trains.map(([number,from,to,arr,dep,route])=>({number,from,to,arr,dep,route}));
      } else {
        rows=catalog.board(name,date.value);
        rows.sort((a,b)=>Number(!!a.pass)-Number(!!b.pass) ||
          ((a.arr??a.dep??0)%1440)-((b.arr??b.dep??0)%1440) || a.number.localeCompare(b.number,"zh",{numeric:true}));
      }
      const day=date.value, compactDay=day.replaceAll("-","");
      const outside=!isOriginal && source.value==="national" && !rows.length &&
        (compactDay<base.range[0] || compactDay>base.range[1]);
      const trains=group("trains",outside?"本站车次 · 当天无快照":`本站车次 · ${rows.length}`,open.has("trains")), services=trains.body;
      if(outside && options.history)filter.placeholder="输入完整车次查历史排图";
      filter.setAttribute("aria-label",filter.placeholder);
      services.append(node("small",isOriginal ? original.hasBoard ? `原站班表更新于 ${original.update || "未知日期"}` : "原站未提供本站班表。" :
        `${source.value==="local" ? "本机库" : "全国铁路快照"} ${catalog.edition} · ${date.value}`),filter);
      const status=node("p"), result=node("div"), pager=node("div",null,"directory-pager");
      status.setAttribute("role","status"); services.append(status,result,pager);
      let queryVersion=0;
      if(outside && options.history){
        const submit=button("查本站历史车次",searchHistory);
        services.insertBefore(submit,status);
        filter.addEventListener("keydown",event=>{
          if(event.key==="Enter"){event.preventDefault();void searchHistory();}
        });
        async function searchHistory(){
          const token=++queryVersion, train=filter.value.normalize("NFKC").trim().toUpperCase();
          const current=()=>token===queryVersion && services.isConnected;
          result.replaceChildren();
          if(!/^[A-Z]{0,3}\d{1,6}[A-Z]?(?:\/[A-Z]{0,3}\d{1,6}[A-Z]?){0,5}$/.test(train)){
            status.textContent="请填写完整车次，例如 G6976。";return;
          }
          status.textContent="正在按本站日期查排图…";
          try{
            const data=await options.history.read(day,train,name,msg=>{if(current())status.textContent=msg;});
            if(!current())return;
            const count=data.matches.reduce((n,row)=>n+row.indices.length,0);
            if(count)status.textContent=`${day} · ${train} 在${name}有 ${count} 次排图停靠。`;
            else if(!data.covered)status.textContent="历史排图未收录所选日期。";
            else if(data.sameDayRuns)status.textContent=`已查到 ${train} 的排图，未列 ${day} 在${name}停靠。`;
            else status.textContent=`已收录的排图里没有查到 ${train} 当天在${name}的记录。`;
            const origins=new Set();
            for(const row of data.matches){
              const labels=StationCatalog.stopLabels(row.calls.map(call=>call[0]));
              for(const index of row.indices){
                const [,arrival,departure]=row.calls[index];
                const times=[arrival==null?"始发":`${StationCatalog.clock(arrival)} 到`,
                  departure==null?"终到":`${StationCatalog.clock(departure)} 开`];
                result.append(node("p",`${labels[index]}　${times.join(" / ")}`));
              }
              origins.add(row.origin);
            }
            if(!count && data.sameDayRuns)origins.add(day);
            for(const origin of origins)result.append(button(`查看 ${origin} 始发的完整排图`,()=>options.history.open(train,origin)));
          }catch(error){if(current())status.textContent=error.message||"历史排图暂时无法读取，请重试。";}
        }
      }
      if (!isOriginal && !rows.length && name.endsWith("所")) services.append(node("small","线路所通常没有客运时刻。有匹配径路的本机库可查通过车次。"));
      let page=0;
      function display() {
        result.replaceChildren(); pager.replaceChildren();
        const q=StationCatalog.stationKey(filter.value).toUpperCase();
        const found=rows.filter(r=>[r.number,r.from,r.to].some(text=>StationCatalog.stationKey(text).toUpperCase().includes(q)));
        const pages=Math.max(1,Math.ceil(found.length/30)), start=page*30;
        const range=outside ? base.range.map(s=>`${s.slice(0,4)}-${s.slice(4,6)}-${s.slice(6)}`) : [];
        status.textContent=outside ? `全国快照仅收录 ${range.join(" 至 ")} 的始发日。` :
          found.length ? `${found.length} 条记录 · 第 ${page+1} / ${pages} 页` : "没有匹配的车次记录。";
        for (const row of found.slice(start,start+30)) {
          const timing=isOriginal ? [row.arr,row.dep].filter(Boolean).join(" / ") : row.pass ? (row.possible ? "通过 · 跨夜区间，通过日期待核" : "通过 · 时刻未公布") :
            [row.arr==null ? "始发" : StationCatalog.clock(row.arr),row.dep==null ? "终到" : StationCatalog.clock(row.dep)].join(" / ");
          const box=disclosure(result,row.number,body=>{
            if (row.detail) trainDetail(body,row.detail(),row.origin,row.index);
            else {
              const primary=row.number.split("/")[0];
              body.append(node("p",`${row.from} → ${row.to} · 本站 ${timing}`));
              if (row.route || /^[A-Z0-9]+$/.test(primary)) body.append(link("原站全程停站与时刻",geo+"route/"+encodeURIComponent(row.route || "CN/"+primary)));
              const matches=base.board(station,date.value).filter(r=>StationCatalog.matchesReference(r,row));
              if (matches.length===1) {
                body.append(node("p",`同车次全国快照 · ${base.edition}`)); trainDetail(body,matches[0].detail(),matches[0].origin,matches[0].index);
              }
            }
          });
          if(row.origin)box.dataset.origin=row.origin;
          const crossesMidnight=!isOriginal && row.arr!=null && row.dep!=null && Math.floor(row.arr/1440)!==Math.floor(row.dep/1440);
          if(crossesMidnight)box.firstChild.append(node("small",row.origin+" 始发"));
          box.firstChild.append(node("span",`${StationCatalog.stationKey(row.from)} → ${StationCatalog.stationKey(row.to)}`),node("small",timing));
        }
        if (pages>1) {
          [["首页",0],["上一页",page-1],["下一页",page+1],["末页",pages-1]].forEach(([text,target])=>{
            const b=button(text,()=>{page=target;display();trains.head.scrollIntoView({block:"nearest"});});
            b.disabled=target===page || target<0 || target>=pages; pager.append(b);
          });
        }
      }
      filter.oninput=()=>{++queryVersion;page=0;display();};
      let rendered=false;
      const showTrains=()=>{
        if (!rendered && trains.box.open) { display(); rendered=true; }
      };
      trains.box.ontoggle=showTrains; showTrains();
    }
    source.onchange=draw; date.onchange=()=>{if(date.value) draw();}; draw();
    return {selectSource(value){source.value=value;draw();}};
  }
  return {mount, get national(){return nationalIndex ||= StationCatalog.national(globalThis.atlasRailDirectory);}};
})();
