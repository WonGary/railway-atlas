// Dated KTZ station boards and route tables are parsed as text, never as code.
// Shared by JavaScriptCore, the browser and the local schedule builder.
globalThis.CorridorDates=(()=>{
  "use strict";
  const require=(ok,msg)=>{if(!ok)throw Error(msg)};
  const valid=d=>typeof d==="string"&&/^20\d\d-\d\d-\d\d$/.test(d)&&
    Number.isFinite(Date.parse(d+"T00:00:00Z"))&&day(d,0)===d;
  function day(d,n){return new Date(Date.parse(d+"T00:00:00Z")+86400000*n).toISOString().slice(0,10)}
  const local=(d,m)=>day(d,Math.floor(m/1440));
  const dmy=d=>d.split("-").reverse().join("-");
  function min(s){
    const m=/^([01]\d|2[0-3]):([0-5]\d):00$/.exec(s);
    require(m,"站牌时刻格式变化");return 60*Number(m[1])+Number(m[2]);
  }
  function duration(s){
    const m=/^(?:(\d{1,2})\.)?(\d\d:\d\d:00)$/.exec(s);
    require(m,"站牌行程时长缺失");return 1440*Number(m[1]||0)+min(m[2]);
  }
  const words=s=>s.replace(/<[^>]*>/g," ").replace(/&(?:nbsp|#160|#x[aA]0);/gi," ").replace(/&amp;/g,"&")
    .replace(/\s+/g," ").trim();
  function htmlRows(text){
    require(typeof text==="string"&&text.length<=1_500_000,"站牌内容超限");
    const table=text.match(/<table\b[^>]*>[\s\S]*?<\/table\s*>/i)?.[0];
    require(table,"未找到站牌表格");
    return [...table.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr\s*>/gi)].map(m=>
      [...m[1].matchAll(/<t[hd]\b[^>]*>([\s\S]*?)<\/t[hd]\s*>/gi)].map(x=>words(
        x[1].replace(/<span\b[^>]*class=["'][^"']*\bmobile\s+only\b[^"']*["'][^>]*>[\s\S]*?<\/span\s*>/gi,"")
      )));
  }
  function readBoard(text,req,no,group,depart){
    require(typeof text==="string"&&text.length<=1_500_000&&valid(req.day),"站牌日期无效");
    const fields=new Map();
    for(const m of text.matchAll(/<input\b[^>]{1,1500}>/gi)){
      const attr=k=>m[0].match(new RegExp("\\b"+k+"\\s*=\\s*['\"]([^'\"]*)['\"]","i"))?.[1];
      const name=attr("name");
      if(name==="station_schedule_form[station]"||name==="station_schedule_form[date]"){
        require(!fields.has(name),"站牌有重复的站码或日期");fields.set(name,attr("value"));
      }
    }
    const d=dmy(req.day);
    require(fields.get("station_schedule_form[station]")===req.station&&
      fields.get("station_schedule_form[date]")===d&&(" "+words(text)+" ").includes(" - "+d+" "),"站牌站码或日期不匹配");
    const picks=[];let role="";
    for(const row of htmlRows(text)){
      if(row.length===1){
        const title=row[0].toLowerCase();
        role=title.startsWith("өтеу")?"origin":title.startsWith("келет")?"destination":
          title.startsWith("транз")?"through":"";
      }
      if(role!==group||row.length!==7||row[3]!==no)continue;
      if(depart&&row[0]!==depart)continue;
      picks.push(row);
    }
    require(picks.length===1,picks.length?"同号车有多条计划，不能唯一确认":"该日期的站牌未查到对应班次，不据此判定停运");
    const [at,span,arrival,train,from,to]=picks[0];
    return {at,start:min(at),duration:duration(span),end:min(arrival),train,from,to};
  }
  function pattern(seed,train){
    const base=seed.trips.find(t=>t.train===train);
    require(base&&seed.ends?.[train],"该车次不在可补查的线路中");
    return base;
  }
  function departureDay(seed,train,key,boardingDay){
    require(valid(boardingDay),"请选择有效的上车日期");
    const base=pattern(seed,train),row=base.calls.find(c=>c[0]===key);
    require(row&&Number.isInteger(row[2]),"所选车站无可乘车区间");
    const originOffset=seed.stations[base.calls[0][0]].offset;
    return day(boardingDay,-Math.floor((row[2]+seed.stations[key].offset-originOffset)/1440));
  }
  function matchLabel(name,short){
    return !!short&&(short===name||(short.length>=8&&name.startsWith(short)));
  }
  function detail(seed,base,head,text){
    const rows=htmlRows(text),[code,terminus]=seed.ends[base.train];
    const firstName=seed.stations[base.calls[0][0]].source;
    require(rows[0]?.[0]==="№ поезда: "+base.train&&rows[0]?.[1]===firstName+" "+terminus,
      "逐站表的车号或方向不符");
    require(matchLabel(firstName,head.from)&&matchLabel(terminus,head.to),"始发站或终点与线路不符");
    const out=[],untimed=[];
    const origin=seed.stations[base.calls[0][0]].offset;
    let previous=-1,endDepart=null;
    for(const [i,fields]of rows.entries()){
      if(i<2||fields[0]==="Станция")continue;
      require(fields.length===4,"逐站表结构已变化");
      const [title,arrival,dwell,departure]=fields,name=title.replace(/^Станция\s+/,"").trim();
      if(!arrival&&!departure){
        require(base.untimed?.includes(name)&&!dwell,"出现未识别的无时刻站点");
        untimed.push(name);continue;
      }
      const key=base.calls[out.length]?.[0],station=seed.stations[key];
      require(station&&station.source===name,"停站次序与参考轨道不同");
      const stamps=[key];
      for(const part of [arrival,departure]){
        if(!part){stamps.push(null);continue}
        let v=min(part)+origin-station.offset;
        while(v<previous)v+=1440;
        require(previous<0||v-previous<850,"车站时钟或跨日次序发生变化");
        stamps.push(v);previous=v;
      }
      if(dwell)require(stamps[1]!==null&&stamps[2]!==null&&stamps[2]-stamps[1]===duration(dwell),"停留时长与到发时刻不符");
      out.push(stamps);
      if(base.beyond&&out.length===base.calls.length){endDepart=stamps[2];stamps[2]=null;break}
    }
    require(out.length===base.calls.length&&out[0][2]===head.start&&out[0][1]===null&&
      out.at(-1)[2]===null&&JSON.stringify(untimed)===JSON.stringify(base.untimed||[]),"停站或边境标记与既有资料不符");
    return {calls:out,endDepart,code};
  }
  // A checked record only carries times and bounded identifiers. Locations,
  // operators, source URLs and station names always come from bundled data.
  function verify(seed,v){
    require(v&&v.schema===1&&valid(v.day)&&valid(v.checked)&&typeof v.train==="string","核对记录无效");
    const base=pattern(seed,v.train),stations=seed.stations;
    require(v.track===seed.trackFiles[base.line].sha256&&v.terminal===seed.ends[v.train][0],"计划或轨道版本不匹配");
    require(Array.isArray(v.calls)&&v.calls.length===base.calls.length,"停站表不完整");
    const ok=n=>Number.isSafeInteger(n)&&n>=0&&n<20160;
    const calls=v.calls.map((c,i)=>{
      require(Array.isArray(c)&&c.length===3&&c[0]===base.calls[i][0],"所选日期停站有变");
      const [k,a,b]=c;
      require((i===0?a===null:ok(a)&&a>v.calls[i-1][2])&&
        (i===v.calls.length-1?b===null:ok(b)&&(i===0?b<1440:b>=a)),"到发时刻缺失或时间倒退");
      if(i){
        const aa=stations[k].xy,bb=stations[v.calls[i-1][0]].xy;
        const direct=111.195*Math.hypot(aa[1]-bb[1],(aa[0]-bb[0])*Math.cos((aa[1]+bb[1])*Math.PI/360));
        require(direct*60/(a-v.calls[i-1][2])<=275&&a-v.calls[i-1][2]<850,"区间时长超出可核实范围");
      }
      return [k,a,b];
    });
    const first=calls[0][2],end=calls.at(-1)[1];
    const offset=stations[calls.at(-1)[0]].offset-stations[calls[0][0]].offset;
    require(ok(v.duration)&&ok(v.at)&&ok(v.remaining)&&v.at+v.remaining===first+v.duration&&
      (base.beyond?v.remaining>0&&v.at>=end:v.remaining===0&&v.at===end)&&v.endDay===local(v.day,v.at+offset),"终到站牌或行程时长未通过");
    if(v.train==="317Щ"){
      require(Array.isArray(v.zones)&&v.zones.length===4,"跨时区列车缺少换钟依据");
      for(const [i,k] of ["MER","TUR","ILE","ORE"].entries()){
        const c=calls.find(t=>t[0]===k),z=v.zones[i];
        require(z[0]===k&&ok(z[1])&&first+v.duration-c[2]===z[1],"跨时区剩余时长不一致");
      }
    }
    const record={line:base.line,id:v.train+"-"+v.day,source:base.source,train:base.train,day:v.day,calls,
      checked:v.checked,untimed:base.untimed||[]};
    if(base.beyond)record.beyond=base.beyond;
    return record;
  }
  function next(seed,train,d,checked,replies){
    require(valid(d)&&valid(checked),"运行日无效");
    const base=pattern(seed,train);
    const board={station:base.source,day:d};
    if(!replies.length)return board;
    const head=readBoard(replies[0],board,train,"origin");
    if(replies.length===1)return {...board,train,time:head.at};
    const {calls,endDepart,code}=detail(seed,base,head,replies[1]);
    const origin=seed.stations[calls[0][0]].offset;
    const offset=k=>seed.stations[k].offset-origin;
    const endStamp=base.beyond?endDepart:calls.at(-1)[1];
    require(Number.isInteger(endStamp),"缺少末站时刻");
    const endClock=endStamp+offset(calls.at(-1)[0]);
    const req={station:code,day:local(d,endClock)};
    if(replies.length===2)return req;
    const final=readBoard(replies[2],req,train,base.beyond?"through":"destination",base.beyond?null:head.at);
    require(final.from===head.from&&final.to===head.to&&final.end===head.end&&
      (base.beyond?final.start===endClock%1440:final.end===endClock%1440&&final.duration===head.duration),
      "到站日期或方向未核实");
    const record={schema:1,train,day:d,checked,track:seed.trackFiles[base.line].sha256,calls,
      duration:head.duration,terminal:code,endDay:req.day,at:endStamp,remaining:base.beyond?final.duration:0};
    if(train==="317Щ"){
      record.zones=[];
      for(const [k,station] of [["MER","5900893"],["TUR","2700850"],["ILE","2704820"],["ORE","2040210"]]){
        const stamp=calls.find(v=>v[0]===k)[2]+offset(k);
        const query={station,day:local(d,stamp)},i=3+record.zones.length;
        if(!replies[i])return query;
        const row=readBoard(replies[i],query,train,"through");
        require(row.from===head.from&&row.to===head.to&&row.start===stamp%1440&&row.end===head.end,"跨时区站牌不匹配");
        record.zones.push([k,row.duration]);
      }
    }
    verify(seed,record);
    return {record};
  }
  function merge(seed,records){
    require(Array.isArray(records)&&records.length<=256,"本机日期记录过多");
    const trips=new Map(seed.trips.map(t=>[t.id,t])),seen=new Set();
    for(const v of records){
      const row=verify(seed,v);
      require(!seen.has(row.id),"日期包中存在重复车次");
      seen.add(row.id);
      const previous=trips.get(row.id);
      if(previous?.operator)row.operator=previous.operator;
      if(!previous||row.checked>=(previous.checked||seed.asOf))trips.set(row.id,row);
    }
    return {...seed,trips:[...trips.values()]};
  }
  function bundled(seed){
    if(!Array.isArray(seed.supplement))return seed;
    return merge(seed,seed.supplement.map(v=>{
      const base=pattern(seed,v.train);
      return {...v,schema:1,calls:v.calls||base.calls,track:seed.trackFiles[base.line].sha256,terminal:seed.ends[v.train][0]};
    }));
  }
  function accept(seed,record,train,key,boardingDay){
    const trip=verify(seed,record),c=trip.calls.find(r=>r[0]===key);
    require(train===trip.train&&c&&Number.isInteger(c[2])&&
      local(trip.day,c[2]+seed.stations[key].offset-seed.stations[trip.calls[0][0]].offset)===boardingDay,
      "上车日未对应，已保留原计划");
    return trip;
  }
  // App-local updates are data only. A bad/obsolete entry cannot disable
  // the built-in timetable or make a different track version usable.
  function usable(seed,records){
    const out=new Map();
    if(Array.isArray(records))for(const r of records.slice(-64)){
      try{
        const t=verify(seed,r);
        const existing=out.get(t.id),base=seed.trips.find(row=>row.id===t.id);
        if(t.checked>=seed.asOf&&t.checked>=(base?.checked||"")&&t.checked>=(existing?.checked||""))out.set(t.id,r);
      }catch{}
    }
    return [...out.values()];
  }
  function upsert(seed,records,r,direct=false){
    const t=verify(seed,r),saved=usable(seed,records);
    const current=saved.find(x=>x.train===t.train&&x.day===t.day)||seed.trips.find(x=>x.id===t.id);
    const version=current?.checked||seed.asOf;
    require(t.checked>=version,"本机已有更新的计划，已保留 "+version+" 核对的时刻。");
    if(!direct&&current&&version===t.checked){
      require(JSON.stringify(t.calls)===JSON.stringify(current.calls),"同日两份时刻不一致，请对照哈铁原表。");
      return saved;
    }
    return [...saved.filter(x=>x.train!==t.train||x.day!==t.day),r].slice(-64);
  }
  function source(seed,train,key,boardingDay){
    const d=departureDay(seed,train,key,boardingDay),station=pattern(seed,train).source;
    return "https://bilet.railways.kz/sale/default/station/schedule?station_schedule_form%5Bstation%5D="+
      station+"&station_schedule_form%5Bdate%5D="+dmy(d);
  }
  // Only strings cross the native actor boundary. A player receives the
  // same validated date records as the station index, including when offline.
  function nativeStore(catalog,plans){
    const seed=JSON.parse(catalog);
    let base=seed;
    try{base=seed.supplement?bundled(seed):merge(seed,JSON.parse(plans))}catch{}
    let cache=[],api;
    function install(rows){
      const next=RailCorridors.create(merge(base,rows));
      api=next;cache=rows;
      return JSON.stringify(rows);
    }
    return {
      get api(){return api},
      restore(text){
        let records=[];
        try{if(text.length<256000)records=usable(base,JSON.parse(text))}catch{}
        return install(records);
      },
      add(text,train,key,date){
        const v=JSON.parse(text);
        accept(base,v,train,key,date);
        require(v.checked>=base.asOf,"核对日期过旧，已保留原计划");
        return install(upsert(base,cache,v,true));
      },
      request(train,key,date,checked,replies){
        const day=departureDay(seed,train,key,date);
        const q=next(seed,train,day,checked,replies);
        if(!q.record)return q;
        accept(seed,q.record,train,key,date);
        return {result:JSON.stringify(q.record)};
      }
    };
  }
  return {next,verify,merge,bundled,departureDay,accept,valid,usable,upsert,source,nativeStore};
})();
