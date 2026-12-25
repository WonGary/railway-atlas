// The browser and the native JavaScriptCore reader use the same timetable and
// trajectory checks. This module has no DOM, storage, network or clock access.
globalThis.RailCorridors = (() => {
  "use strict";
  const check = (ok, reason) => { if (!ok) throw Error(reason); };
  const key = text => String(text || "").normalize("NFKD").toLowerCase()
    .replace(/[^\p{L}\p{N}]/gu, "");
  const met = (a,b) => 111195*Math.hypot(a[0]-b[0],
    (a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));
  const pos = s => [s.xy[1],s.xy[0]];
  const pad = v => String(v).padStart(2,"0");
  const clock = m => pad(Math.floor(m%1440/60))+":"+pad(m%60);
  const civil = (day,min) => new Date(Date.parse(day+"T00:00:00Z")+
    Math.floor(min/1440)*86400000).toISOString().slice(0,10);
  const iso = d => /^\d{4}-\d\d-\d\d$/.test(d) && Number.isFinite(Date.parse(d+"T00:00:00Z")) && civil(d,0)===d;
  const offsetName = off => "UTC"+(off<0?"−":"+")+Math.abs(off/60);
  const labels = {
    steppe:"阿拉木图 · 塔什干", balkhash:"巴尔喀什湖西岸", burabay:"布拉拜湖区",
    bishkek:"比什凯克 · 莫斯科", silk:"撒马尔罕 · 布哈拉", amudarya:"杜尚别 · 阿特劳",
    minsk:"明斯克 · 莫斯科", vitebsk:"明斯克 · 维捷布斯克", gomel:"明斯克 · 戈梅利",
    neva:"圣彼得堡 · 莫斯科"
  };
  const source = r => "https://bilet.railways.kz/sale/default/station/schedule?"+
    "station_schedule_form%5Bstation%5D="+r.source+"&station_schedule_form%5Bdate%5D="+r.day.split("-").reverse().join("-");
  const modeOK = mode => !["subway","tram","tram_stop","monorail","light_rail"].includes(mode);
  function create(data){
    check(data?.schema===2 && iso(data.asOf) && Array.isArray(data.trips) && data.trips.length &&
      /^[0-9a-f]{64}$/.test(data.trackSHA256),"国际列车资料版本无效");
    const stations=data.stations, countries=data.countries;
    for(const [line,spec] of Object.entries(data.trackFiles)){
      check(Object.hasOwn(labels,line)&&Number.isSafeInteger(spec.bytes)&&spec.bytes>0&&spec.bytes<=2_000_000&&
        /^[0-9a-f]{64}$/.test(spec.sha256),"线路分段清单无效");
    }
    const stop = k => {
      check(typeof k==="string" && Object.hasOwn(stations,k),"停站记录缺失");
      return stations[k];
    };
    const pins=Object.entries(stations).map(([id,s])=>{
      check(/^[A-Z]{3}$/.test(id) && s.name && s.zh && countries[s.country] &&
        Array.isArray(s.xy)&&s.xy.length===2&&s.xy.every(Number.isFinite)&&
        Math.abs(s.xy[0])<=180&&Math.abs(s.xy[1])<=85 &&
        Number.isInteger(s.offset)&&Math.abs(s.offset)<=840&&s.zone,"车站坐标或时区无效");
      const aliases=[...new Set([s.name,s.zh,s.zh.replace(/站$/,""),s.local,s.source,...s.aliases].map(key).filter(Boolean))];
      const provider=countries[s.country]+" · 国际列车";
      return {id:"sample:"+id,code:id,name:s.zh,local:s.local,english:s.name,provider,
        lat:s.xy[1],lon:s.xy[0],osm:s.osm,aliases,country:s.country};
    });
    const runs=new Map(), boardIndex=new Map(), directions=new Map();
    for(const r of data.trips){
      check(iso(r.day)&&r.id===r.train+"-"+r.day&&!runs.has(r.id)&&/^[0-9]{3,4}[А-ЯЁ]$/u.test(r.train)&&
        /^\d{7}$/.test(r.source)&&Object.hasOwn(labels,r.line),"车次编号或日期有歧义");
      check(Array.isArray(r.calls)&&r.calls.length>=2&&r.calls.length<=250,"停站表不完整");
      check(Object.hasOwn(data.trackFiles,r.line),"此班次没有对应的轨道分段");
      const list=r.calls, origin=stop(list[0][0]), seen=new Set();
      const displays=list.map(([k,a,b],i)=>{
        const s=stop(k), last=i===list.length-1;
        const valid=m=>Number.isInteger(m)&&m>=0&&m<14*1440;
        check(!seen.has(k)&&(i===0?a===null:(valid(a)&&a>list[i-1][2])) &&
          (last?b===null:(valid(b)&&(i?b>=a:b<1440))),"停站、运行方向或到发时刻不连续");
        seen.add(k);
        const shift=s.offset-origin.offset;
        const local=m=>m===null?null:m+shift;
        const stamp=m=>m===null?"":civil(r.day,local(m))+" "+clock(local(m));
        return {key:k,name:s.zh,local:s.name,cc:s.country,zone:offsetName(s.offset),
          arrival:stamp(a),departure:stamp(b),minutes:a===null||b===null?0:b-a};
      });
      const endpoints=[...new Set(displays.map(v=>v.cc))];
      const countriesText=endpoints.map(cc=>countries[cc]).join(" → ");
      const service={id:r.id,train:r.train,line:r.line,day:r.day,checked:r.checked||data.asOf,head:origin.zh,
        title:labels[r.line],to:displays.at(-1).name,fromKey:list[0][0],toKey:list.at(-1)[0],
        operator:r.operator||"",beyond:r.beyond||"",url:source(r),calls:displays,countries:countriesText,
        codes:endpoints,start:displays[0].departure,end:displays.at(-1).arrival,
        minutes:list.at(-1)[1]-list[0][2],untimed:r.untimed||[]};
      runs.set(r.id,{r,service});
      const direction=[r.line,r.train,...list.map(a=>a[0])].join("/");
      if(!directions.has(direction))directions.set(direction,[]);
      directions.get(direction).push(service);
      displays.forEach((call,i)=>{
        if(!boardIndex.has(call.key))boardIndex.set(call.key,[]);
        const at=call.departure||call.arrival;
        boardIndex.get(call.key).push({...service,index:i,date:at.slice(0,10),when:at.slice(11),
          terminal:!call.departure,clock:call.zone,remaining:call.departure?list.at(-1)[1]-list[i][2]:0});
      });
    }
    const pinByKey=new Map(pins.map(p=>[p.code,p]));
    const entries=[...directions.values()].map(group=>{
      group.sort((a,b)=>a.day.localeCompare(b.day));
      return {...group[0],days:group.map(r=>r.day),ids:group.map(r=>r.id)};
    });
    // Match a catalog ID first. Map clicks must match the corresponding OSM
    // identity or a unique name AND location. Never turn a nearby metro into rail.
    function identify(p){
      if(!modeOK(p?.mode)||!Number.isFinite(p?.lat)||!Number.isFinite(p?.lon))return "";
      const names=(p.alias||[]).concat([p.name]).map(key).filter(Boolean);
      const found=pins.filter(pin=>{
        if(met([pin.lat,pin.lon],[p.lat,p.lon])>400)return false;
        if(p.pid)return p.pid===pin.id;
        if(p.id===pin.osm)return true;
        if(p.id&&/^node\/\d+$/.test(p.id)&&p.id!==pin.osm)return false;
        return names.some(value=>pin.aliases.includes(value));
      });
      return found.length===1?found[0].code:"";
    }
    function search(input){
      const value=key(input);
      if(value.length<2)return pins.filter(p=>p.name===value);
      const scores=new Map();
      for(const pin of pins){
        const n=pin.aliases.findIndex(s=>s===value);
        if(n>=0)scores.set(pin.code,0);
        else if(pin.aliases.some(a=>a.startsWith(value)))scores.set(pin.code,1);
        else if(pin.aliases.some(a=>a.includes(value)))scores.set(pin.code,2);
      }
      // A train lookup returns its boarding station, not all of its stops.
      if(/^\d{3,4}[a-zа-яё]?$/.test(value))for(const v of entries){
        if(key(v.train).startsWith(value.replace(/x$/,"х").replace(/t$/,"т")))scores.set(v.fromKey,0);
      }
      return pins.filter(p=>scores.has(p.code)).sort((a,b)=>scores.get(a.code)-scores.get(b.code));
    }
    function board(k){
      const station=stop(k);
      const rows=(boardIndex.get(k)||[]).slice().sort((a,b)=>a.date.localeCompare(b.date)||
        Number(a.terminal)-Number(b.terminal)||a.when.localeCompare(b.when));
      return {station:k,name:station.zh,english:station.name,local:station.local,
        country:countries[station.country],zone:offsetName(station.offset),
        dates:[...new Set(rows.map(r=>r.date))],rows};
    }
    const tracks=new Map();
    function geometry(path,tag){
      if(path&&tracks.get(tag)?.path===path)return tracks.get(tag).coords;
      check(Array.isArray(path?.deltas)&&path.deltas.length>=4&&path.deltas.length<=500000&&
        path.deltas.length%2===0&&path.stops,"轨道资料缺失");
      let lat=0,lon=0;const coords=[];
      for(let i=0;i<path.deltas.length;i+=2){
        const x=path.deltas[i],y=path.deltas[i+1];
        check(Number.isSafeInteger(x)&&Number.isSafeInteger(y),"轨道坐标无效");
        lat+=x;lon+=y;
        const pt=[lat/1e7,lon/1e7];
        check(Math.abs(pt[0])<=85&&Math.abs(pt[1])<=180,"轨道坐标越界");
        if(coords.length){
          const gap=met(coords.at(-1),pt);
          check(gap>0&&gap<1500,"轨道不连续，已保留原旅程");
        }
        coords.push(pt);
      }
      let prior=-1;
      for(const [k,i] of Object.entries(path.stops)){
        check(Number.isInteger(i)&&i>prior&&i<coords.length&&met(coords[i],pos(stop(k)))<=250,
          "停站无法对应到连续轨道");
        prior=i;
      }
      tracks.set(tag,{path,coords});
      return coords;
    }
    function journey(paths,id,k,day,first,last){
      const hit=runs.get(id);
      check(hit&&Number.isInteger(first)&&Number.isInteger(last)&&first>=0&&last>first&&
        last<hit.r.calls.length,"请先选择有效的乘车区间");
      const {r,service}=hit;
      check(r.calls[first][0]===k&&service.calls[first].departure.slice(0,10)===day,
        "所选车站或上车日期已变化，请重新选择");
      const path=paths?.[r.line], coords=geometry(path,r.line), from=stop(k);
      const rows=r.calls.slice(first,last+1);
      const indices=rows.map(([key])=>path.stops[key]);
      const sign=Math.sign(indices[1]-indices[0]);
      check(sign&&indices.every((v,i)=>Number.isInteger(v)&&(!i||(v-indices[i-1])*sign>0)),
        "列车站序与参考线不符");
      const legs=indices.slice(1).map((end,i)=>sign>0?coords.slice(indices[i],end+1):coords.slice(end,indices[i]+1).reverse());
      const shift=from.offset-stop(r.calls[0][0]).offset;
      const delta=shift-1440*Math.floor((rows[0][2]+shift)/1440);
      const stops=rows.map(([code,a,b],i)=>({name:stop(code).zh,
        arrival:i===0?null:a+delta,departure:i===rows.length-1?null:b+delta,
        coordinate:coords[indices[i]],stationKey:code,stationOffset:stop(code).offset,stationZone:stop(code).zone}));
      check(stops[0].departure>=0&&stops[0].departure<1440&&stops.at(-1).arrival>stops[0].departure,
        "上车时刻无法确定");
      const clockLabel=offsetName(from.offset);
      const note=["按 "+r.day+" 始发的站牌计划模拟，播放时钟统一用上车站 "+clockLabel+"。",
        "© OpenStreetMap 贡献者，参考走向，不代表指定股道或实时位置。",
        r.beyond?"原车终到"+r.beyond+"，本例仅覆盖至"+service.to+"。":"",
        r.line==="amudarya"?"库姆库尔干站两侧分别匹配，站内换向仅作示意。":"",
        r.line==="bishkek"?"梅尔克及以前按 UTC+6，土西铁路站至伊列茨克按 UTC+5，奥伦堡起按 UTC+3 列示铁路时刻。":""].join("");
      return {id:"sample:"+id+"/"+first+"-"+last,train:r.train,serviceDate:day,
        timeZone:from.zone,clockLabel,clockOffset:from.offset,stops,legs,stopCoordinates:stops.map(s=>s.coordinate),
        geometryAvailable:true,referenceSimulation:true,geometryKinds:legs.map(()=>3),
        source:{title:"哈铁站牌 · OSM 参考走向",url:service.url,retrievedOn:service.checked,note}};
    }
    return {countries,entries,pins,lineOf:id=>runs.get(id)?.r.line,asOf:data.asOf,trackSHA256:data.trackSHA256,trackFiles:data.trackFiles,
      search,board,journey,identify,match:(id,query)=>{
        const v=runs.get(id)?.service,q=key(query);
        if(!v)return false;
        if(!q)return true;
        return [v.train,v.countries,v.operator,v.title,...v.calls.flatMap(c=>
          [c.name,c.local,...pinByKey.get(c.key).aliases])].some(s=>key(s).includes(q))||
          key(v.train)===q.replace(/x$/,"х").replace(/t$/,"т");
      }};
  }
  function sectionClock(full,from,to){
    const departure=full.stops[from].departure;
    const base=full.stops[from];
    check(Number.isInteger(departure)&&from<to&&full.stops[to],"请重新选择上车站和下车站");
    const shift=base.stationOffset-full.clockOffset;
    const days=Math.floor((departure+shift)/1440);
    const local=m=>m===null?null:m+shift-days*1440;
    const note=full.source.note.replace("上车站 "+full.clockLabel+"。","上车站 "+offsetName(base.stationOffset)+"。");
    return {source:{...full.source,note},serviceDate:civil(full.serviceDate,departure+shift),timeZone:base.stationZone,
      clockOffset:base.stationOffset,clockLabel:offsetName(base.stationOffset),
      stops:full.stops.slice(from,to+1).map((s,i)=>({...s,arrival:i===0?null:local(s.arrival),
        departure:i===to-from?null:local(s.departure)}))};
  }
  return {create,sectionClock};
})();
