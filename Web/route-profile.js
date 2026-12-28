// On-demand global relation geometry. Browser requests use their genuine page Referer.
const RouteProfile = (() => {
  const cache = new Map(), pending = new Map(), maxAge = 6 * 60 * 60 * 1000;
  let nextRequestAt=0, activeProfileToken=0, profileSequence=0;
  async function requestTurn(){
    for(;;){
      const now=Date.now(),wait=Math.max(0,nextRequestAt-now);
      if(wait>2000)throw Error("线路服务限流，请稍后再试");
      if(wait)await new Promise(resolve=>setTimeout(resolve,wait));
      const resumed=Date.now();
      if(resumed<nextRequestAt)continue;
      nextRequestAt=resumed+1000;
      return;
    }
  }
  const fields = [["编号","ref"],["网络","network"],["运营方","operator"],["起点","from"],["终点","to"],
    ["限速","maxspeed"],["轨距","gauge"],["供电","electrified"],["电压","voltage"],["桥梁","bridge"],["隧道","tunnel"]];
  const relationNumber = route => {
    const id = String(route?.id || "");
    const match = /^(?:relation\/)?([1-9][0-9]{0,15})$/.exec(id);
    return match?.[1] || null;
  };
  function relationsFrom(tags,provided=[]) {
    // Explicit raw membership takes precedence over inferred rendering aliases.
    const explicit=typeof tags?.line_routes==="string" && tags.line_routes.length>0;
    let rows=!explicit && !tags?.["atlas:routeMatch"] && Array.isArray(provided)?provided.slice():[];
    if(!rows.length&&typeof tags?.line_routes==="string"){
      const raw=tags.line_routes;
      try{const parsed=JSON.parse(raw);if(Array.isArray(parsed))rows=parsed;}catch{}
      if(!rows.length){
        const decoded=raw.replace(/\\x([0-9a-fA-F]{2})/g,(_,hex)=>String.fromCharCode(parseInt(hex,16)));
        const records=decoded.split(/[\u001d\u001f\n]+/).filter(Boolean);
        for(const record of records){
          const fields=record.split("\u001e");
          for(let i=0;i+2<fields.length;i+=3)rows.push({route_id:fields[i],color:fields[i+1],label:fields[i+2]});
        }
      }
    }
    const seen=new Set(),result=[];
    for(const row of rows.slice(0,32)){
      const rawID=row?.id||row?.route_id||row?.osm_id;
      const id=String(rawID??"").startsWith("relation/")?String(rawID):/^[0-9]+$/.test(String(rawID??""))?`relation/${rawID}`:"";
      if(!/^relation\/[0-9]+$/.test(id)||seen.has(id))continue;
      seen.add(id);
      const routeTags={...(row.tags&&typeof row.tags==="object"?row.tags:row)};
      const color=row.color||row.colour||routeTags.colour;
      if(color)routeTags.colour=color;
      routeTags.route=routeTags.route||(["subway","tram","light_rail","monorail"].includes(tags?.railway)?tags.railway:"train");
      if(!routeTags["atlas:routeSource"])routeTags["atlas:routeSource"]=explicit?"OpenRailwayMap line_routes":"OSM route relation";
      result.push({...row,id,name:row.name||row.label||row.ref||routeTags.ref||id,tags:routeTags});
    }
    return result;
  }
  function metres(a,b) {
    const radians=Math.PI/180,lat1=a[1]*radians,lat2=b[1]*radians,dLat=lat2-lat1,dLon=(b[0]-a[0])*radians;
    const h=Math.sin(dLat/2)**2+Math.cos(lat1)*Math.cos(lat2)*Math.sin(dLon/2)**2;
    return 6371008.8*2*Math.atan2(Math.sqrt(h),Math.sqrt(Math.max(0,1-h)));
  }
  const source="OSM · QLever";
  const prefix='PREFIX k:<https://www.openstreetmap.org/wiki/Key:> PREFIX geo:<http://www.opengis.net/ont/geosparql#> PREFIX osm:<https://www.openstreetmap.org/> PREFIX m:<https://www.openstreetmap.org/relation/> PREFIX geof:<http://www.opengis.net/def/function/geosparql/> ';
  const kinds='"rail" "narrow_gauge" "light_rail" "subway" "monorail" "tram" "funicular"';
  const lookups=new Map();
  let pausedUntil=0;
  async function query(body,signal){
    if(typeof AtlasPrefs!=="undefined"&&AtlasPrefs.value.mode!=="online")throw Error("已切换为离线模式");
    const prior=lookups.get(body);
    if(prior&&Date.now()-prior.time<1800000)return prior.rows;
    if(Date.now()<pausedUntil)throw Error("线路查询限流，暂用已有资料");
    const controller=new AbortController(), abort=()=>controller.abort();
    signal?.throwIfAborted();signal?.addEventListener("abort",abort,{once:true});
    const timer=setTimeout(abort,15000);
    try {
      const response=await fetch("https://qlever.dev/api/osm-planet?query="+encodeURIComponent(prefix+body),{
        headers:{Accept:"application/sparql-results+json"},credentials:"omit",signal:controller.signal});
      if([403,429].includes(response.status))pausedUntil=Date.now()+1000*Math.max(response.status===403?900:60,Number(response.headers.get("Retry-After"))||0);
      if(!response.ok)throw Error("OSM 线路查询 HTTP "+response.status);
      if(Number(response.headers.get("Content-Length"))>12000000)throw Error("线路资料过大");
      const reader=response.body.getReader(),decoder=new TextDecoder();
      let text="",total=0;
      for(;;){
        const {value,done}=await reader.read();if(done)break;
        total+=value.length;if(total>12000000){abort();throw Error("线路资料过大");}
        text+=decoder.decode(value,{stream:true});
      }
      const raw=JSON.parse(text+decoder.decode()).results.bindings;
      const rows=raw.map(row=>Object.fromEntries(Object.entries(row).map(([k,v])=>[k,v.value])));
      if(total<1500000){if(lookups.size>=12)lookups.delete(lookups.keys().next().value);lookups.set(body,{rows,time:Date.now()});}
      return rows;
    } finally {clearTimeout(timer);signal?.removeEventListener("abort",abort);}
  }
  function readWay({way,g,kind="rail",...tags}){
    if(!/^https:\/\/www\.openstreetmap\.org\/way\/[1-9]\d*$/.test(way)||!/^LINESTRING\([^)]+\)$/.test(g))throw Error("轨道格式异常");
    const id="way/"+way.split("/").pop();
    const coordinates=g.slice(11,-1).split(",").map(p=>p.trim().split(/\s+/).map(Number));
    if(coordinates.length<2||coordinates.some(p=>p.length!==2||!p.every(Number.isFinite)||Math.abs(p[0])>180||Math.abs(p[1])>85))throw Error("轨道坐标无效");
    return {id,coordinates,tags:{...tags,railway:kind,"atlas:source":source,"atlas:osm":id}};
  }
  async function tracks(w,s,e,n,signal){
    if(![w,s,e,n].every(Number.isFinite)||w< -180||s< -85||e>180||n>85||w>=e||s>=n||e-w>.32||n-s>.21)return [];
    const polygon=[ [w,s],[e,s],[e,n],[w,n],[w,s] ].map(p=>p.join(" ")).join(",");
    const rows=await query('SELECT ?way ?kind ?maxspeed ?name ?ref ?service ?usage ?g WHERE { VALUES ?kind {'+kinds+'} ?way a osm:way; k:railway ?kind; geo:hasGeometry/geo:asWKT ?g . FILTER geof:sfIntersects("POLYGON(('+polygon+'))"^^geo:wktLiteral, ?g) OPTIONAL {?way k:maxspeed ?maxspeed} OPTIONAL {?way k:name ?name} OPTIONAL {?way k:ref ?ref} OPTIONAL {?way k:service ?service} OPTIONAL {?way k:usage ?usage} } LIMIT 1400',signal);
    return rows.map(readWay);
  }
  async function routes(way,signal){
    if(!/^way\/[1-9]\d*$/.test(way))throw Error("轨道标识无效");
    const rows=await query('SELECT DISTINCT ?r ?kind ?name ?ref WHERE { ?r m:member/m:member_id <https://www.openstreetmap.org/'+way+'>; k:route ?kind . VALUES ?kind {"train" "railway" "tracks" "light_rail" "subway" "tram" "monorail" "funicular"} OPTIONAL {?r k:name ?name} OPTIONAL {?r k:ref ?ref} } LIMIT 100',signal);
    const result=new Map();
    for(const row of rows){
      if(!/^https:\/\/www\.openstreetmap\.org\/relation\/[1-9]\d*$/.test(row.r))continue;
      const id="relation/"+row.r.split("/").pop();
      result.set(id,{id,name:row.name||row.ref||id,tags:{route:row.kind,ref:row.ref,"atlas:routeSource":source}});
    }
    return [...result.values()];
  }
  async function calls(route,signal){
    const id=relationNumber(route);if(!id)throw Error("线路编号无效");
    const rows=await query('SELECT ?idx ?role ?station ?name ?point WHERE { m:'+id+' m:member ?entry . ?entry m:member_id ?station; m:member_role ?role; m:member_pos ?idx . FILTER(REGEX(STR(?role),"^stop(_|$)")) OPTIONAL {?station k:name ?name} OPTIONAL {?station geo:hasGeometry/geo:asWKT ?point} } ORDER BY ?idx LIMIT 1001',signal);
    if(rows.length>1000)throw Error("停靠记录超过上限");
    const positions=new Map();
    for(const row of rows){
      const point=/^POINT\(([-.\d]+) ([-.\d]+)\)$/.exec(row.point);
      const station=row.station.replace("https://www.openstreetmap.org/","");
      if(!/^\d+$/.test(row.idx))throw Error("停站资料不完整");
      if(!positions.has(row.idx))positions.set(row.idx,{id:station,name:row.name||station,coordinate:point&&Math.abs(+point[1])<=180&&Math.abs(+point[2])<=85?[+point[1],+point[2]]:null});
    }
    return [...positions.values()];
  }
  async function journeyProfile(route,signal){
    const id=relationNumber(route);if(!id)throw Error("线路编号无效");
    const rows=await query('SELECT ?idx ?way ?g WHERE { m:'+id+' m:member ?entry . ?entry m:member_id ?way; m:member_pos ?idx . ?way a osm:way; k:railway ?kind; geo:hasGeometry/geo:asWKT ?g . VALUES ?kind {'+kinds+'} } ORDER BY ?idx LIMIT 5001',signal);
    if(!rows.length||rows.length>5000)throw Error("线路缺少有序轨道成员或超过上限");
    const positions=rows.map(x=>/^\d+$/.test(x.idx)?Number(x.idx):NaN);
    if(!positions.every((n,i)=>Number.isSafeInteger(n)&&(!i||n>positions[i-1])))throw Error("线路顺序不明确");
    const parts=rows.map(row=>readWay(row).coordinates);
    if(parts.reduce((n,p)=>n+p.length,0)>200000)throw Error("线路几何点数超出上限");
    return {parts,positions};
  }
  async function memberProfile(route,signal) {
    const id=relationNumber(route);if(!id)throw Error("线路编号无效");
    const rows=await query('SELECT DISTINCT ?way ?g ?maxspeed ?electrified ?gauge ?voltage ?bridge ?tunnel WHERE { m:'+id+' m:member/m:member_id ?way . ?way a osm:way; k:railway ?kind; geo:hasGeometry/geo:asWKT ?g . VALUES ?kind {'+kinds+'} OPTIONAL {?way k:maxspeed ?maxspeed} OPTIONAL {?way k:electrified ?electrified} OPTIONAL {?way k:gauge ?gauge} OPTIONAL {?way k:voltage ?voltage} OPTIONAL {?way k:bridge ?bridge} OPTIONAL {?way k:tunnel ?tunnel} } LIMIT 5001',signal);
    if(!rows.length||rows.length>5000)throw Error("没有轨道成员或已超过显示上限");
    const ways=[...new Map(rows.map(readWay).map(w=>[w.id,w])).values()];
    const data=decode(route,{id,type:"Feature",properties:{label:route.name},geometry:{type:"MultiLineString",coordinates:ways.map(w=>w.coordinates)}},5000);
    data.memberTracks=ways;
    return data;
  }
  function closest(ways,point,limit){
    const x=111195*Math.cos(point.lat*Math.PI/180);
    function distance(way){
      let best=Infinity;
      for(let i=1;i<way.coordinates.length;i++){
        const [a,b]=way.coordinates[i-1],[c,d]=way.coordinates[i];
        const dx=(c-a)*x,dy=(d-b)*111195,u=(a-point.lng)*x,v=(b-point.lat)*111195;
        const t=Math.min(1,Math.max(0,-(u*dx+v*dy)/Math.max(1e-10,dx*dx+dy*dy)));
        best=Math.min(best,Math.hypot(u+t*dx,v+t*dy));
      }
      return best;
    }
    const ranked=ways.map(w=>[distance(w),w]).filter(([d])=>d<=limit).sort((a,b)=>a[0]-b[0]);
    return ranked.filter(([d])=>d<=ranked[0][0]+Math.max(6,limit*.08)).slice(0,12).map(([,w])=>w);
  }

  function decode(route, body, memberLimit=128) {
    if (!body || body.type!=="Feature" || !body.geometry || !["LineString","MultiLineString"].includes(body.geometry.type))
      throw Error("OpenRailwayMap 未返回线路几何");
    const coordinates=body.geometry.coordinates;
    if(String(body.id)!==relationNumber(route))throw Error("线路 API 返回了另一条关系");
    const raw=body.geometry.type==="LineString"?[coordinates]:coordinates;
    if (!Array.isArray(raw) || !raw.length || raw.length>memberLimit) throw Error("线路几何分支数量无效");
    const parts=raw.map(part=>{
      if(!Array.isArray(part)||part.length<2)throw Error("线路几何分支不完整");
      return part.map(p=>{
        if(!Array.isArray(p)||p.length<2||!p.slice(0,2).every(Number.isFinite)||Math.abs(p[0])>180||Math.abs(p[1])>85)
          throw Error("线路几何含无效坐标");
        return p.slice(0,2);
      });
    });
    const vertices=parts.reduce((n,p)=>n+p.length,0);
    if (vertices>200000) throw Error("线路几何点数无效或超过上限");
    const segmentLengths=parts.map(part=>part.slice(1).map((p,i)=>metres(part[i],p)));
    const lengths=segmentLengths.map(values=>values.reduce((sum,value)=>sum+value,0)/1000);
    return {id:`relation/${relationNumber(route)}`,label:body.properties?.label||route.name||route.ref||route.id,
      parts,segmentLengths,lengths,lengthKilometres:lengths.reduce((a,b)=>a+b,0),components:parts.length};
  }
  function intervals(profile,features,toleranceMetres=12) {
    if(profile.memberTracks)return profile.memberTracks.map((w,i)=>({component:i,start:0,end:profile.lengths[i],way:w.id,tags:w.tags}));
    const distance=(a,b)=>metres([a[0],a[1]],[b[0],b[1]]);
    function samples(path) {
      let total=0;for(let i=1;i<path.length;i++)total+=distance(path[i-1],path[i]);
      if(path.length<2||!Number.isFinite(total)||total<=0)return[];
      const count=Math.min(64,Math.max(2,Math.ceil(total/50)+1));
      if(total/(count-1)>250)return[];
      const out=[];
      for(let n=0;n<count;n++){
        const target=total*n/(count-1);let offset=0;
        for(let i=1;i<path.length;i++){
          const segment=distance(path[i-1],path[i]);
          if(target<=offset+segment||i===path.length-1){
            const f=segment>0?Math.max(0,Math.min(1,(target-offset)/segment)):0;
            out.push([path[i-1][0]+(path[i][0]-path[i-1][0])*f,path[i-1][1]+(path[i][1]-path[i-1][1])*f]);break;
          }offset+=segment;
        }
      }
      return out;
    }
    function projection(point,path,segmentLengths){
      let best=Infinity,km=0,alternate=Infinity,alternateKm=0,cumulative=0;
      for(let i=1;i<path.length;i++){
        const a=path[i-1],b=path[i],cos=Math.cos(point[1]*Math.PI/180),x=(b[0]-a[0])*111195*cos,y=(b[1]-a[1])*111195;
        const px=(a[0]-point[0])*111195*cos,py=(a[1]-point[1])*111195,den=x*x+y*y;
        const f=den?Math.max(0,Math.min(1,-(px*x+py*y)/den)):0,d=Math.hypot(px+f*x,py+f*y),length=segmentLengths[i-1],at=(cumulative+length*f)/1000;
        if(d<best){if(Number.isFinite(best)&&Math.abs(at-km)>.15){alternate=best;alternateKm=km;}best=d;km=at;}
        else if(Math.abs(at-km)>.15&&d<alternate){alternate=d;alternateKm=at;}
        cumulative+=length;
      }
      return {km,distance:best,ambiguous:Number.isFinite(alternate)&&alternate-best<=15&&Math.abs(alternateKm-km)>.15};
    }
    if(profile.parts.reduce((sum,part)=>sum+part.length,0)>4000)return[];
    const segmentLengths=profile.parts.map(part=>part.slice(1).map((point,index)=>distance(part[index],point)));
    const out=[],seen=new Set();
    let examined=0;
    for(const feature of features||[]){
      const member=relationsFrom(feature.tags||{},feature.routes||[]).some(route=>route.id===profile.id);
      if(!member)continue;
      if(++examined>64)break;
      if(!Array.isArray(feature.coordinates)||feature.coordinates.length<2)continue;
      if(!feature.coordinates.every(p=>Array.isArray(p)&&p.length>=2&&p.slice(0,2).every(Number.isFinite)))continue;
      const points=samples(feature.coordinates);if(points.length<2)continue;
      const candidates=[];
      profile.parts.forEach((part,component)=>{
        const values=points.map(point=>projection(point,part,segmentLengths[component]));
        if(values.some(p=>p.distance>toleranceMetres||p.ambiguous))return;
        const delta=values.slice(1).map((p,i)=>p.km-values[i].km);
        if(!delta.every(v=>v>=-.02)&&!delta.every(v=>v<=.02))return;
        const start=Math.min(...values.map(p=>p.km)),end=Math.max(...values.map(p=>p.km));
        const measured=feature.coordinates.slice(1).reduce((n,p,i)=>n+distance(feature.coordinates[i],p),0)/1000;
        if(end-start<.005||Math.abs(end-start-measured)>Math.max(.01,measured*.05))return;
        candidates.push({component,start,end});
      });
      if(candidates.length!==1)continue;
      const candidate=candidates[0],way=feature.tags?.["atlas:osm"]||feature.id||"unknown";
      const key=`${way}/${candidate.component}/${Math.round(candidate.start*1000)}/${Math.round(candidate.end*1000)}`;
      if(!seen.has(key)){seen.add(key);out.push({...candidate,way,tags:feature.tags||{}});}
    }
    return out.sort((a,b)=>a.component-b.component||a.start-b.start);
  }
  async function geometry(route,signal) {
    const id=relationNumber(route);
    if (!id) throw Error("这条关系没有可查询的 OSM 编号");
    const key=`relation/${id}`, old=cache.get(key);
    if (old&&Date.now()-old.time<maxAge) return old.value;
    if (!signal && pending.has(key)) return pending.get(key);
    const task=(async()=>{
      if(typeof AtlasPrefs!=="undefined" && AtlasPrefs.value.mode!=="online")throw Error("离线模式，保留本地资料");
      await requestTurn();
      signal?.throwIfAborted();
      if(typeof AtlasPrefs!=="undefined"&&AtlasPrefs.value.mode!=="online")throw Error("已切换为离线模式");
      const response=await fetch(`https://openrailwaymap.app/api/route/${id}`,{
        credentials:"omit",cache:"default",headers:{Accept:"application/json"},signal:signal?AbortSignal.any([AbortSignal.timeout(15000),signal]):AbortSignal.timeout(15000)
      });
      if (!response.ok) {
        if(response.status===429){
          const rawRetry=response.headers.get("Retry-After"),seconds=Number(rawRetry),date=Date.parse(rawRetry||"");
          const wait=Number.isFinite(seconds)&&seconds>0?seconds*1000:Number.isFinite(date)&&date>Date.now()?date-Date.now():60000;
          nextRequestAt=Math.max(nextRequestAt,Date.now()+wait);
        }
        throw Error(`OpenRailwayMap 线路 API HTTP ${response.status}`);
      }
      if(Number(response.headers?.get("Content-Length"))>20000000)throw Error("线路数据过大");
      const value=decode(route,await response.json());
      cache.set(key,{value,time:Date.now()});
      if(cache.size>64)cache.delete(cache.keys().next().value);
      return value;
    })().finally(()=>{if(pending.get(key)===task)pending.delete(key)});
    if(!signal)pending.set(key,task);
    return task;
  }
  const attributes=[["限速","maxspeed"],["轨距","gauge"],["电压","voltage"],["供电","electrified"],["桥梁","bridge"],["隧道","tunnel"],["列控","train_protection"]];
  function drawProfile(parent,data,rows,stops){
    const make=(tag,text)=>Object.assign(document.createElement(tag),{textContent:text});
    const panel=make("div","");panel.className="profile-plot";
    const part=make("select",""),field=make("select",""),bar=make("div",""),slider=make("input",""),readout=make("output",""),jump=make("button","定位");
    part.setAttribute("aria-label","独立段");field.setAttribute("aria-label","轨道属性");
    data.lengths.forEach((length,i)=>part.add(new Option(`段 ${i+1} · ${length.toFixed(2)} km`,i)));
    if(data.selectedPart>=0)part.selectedIndex=data.selectedPart;
    for(const [label,key] of attributes)if(rows.some(r=>r.tags[key]!=null))field.add(new Option(label,key));
    field.hidden=!field.length;
    bar.className="profile-axis";
    Object.assign(slider,{type:"range",min:0,max:10000,value:0});
    slider.setAttribute("aria-label","沿线位置");jump.type="button";
    const position=()=>data.lengths[part.selectedIndex]*slider.value/10000;
    function read(){
      const km=position(),key=field.value;
      const values=rows.filter(r=>r.component===part.selectedIndex&&r.start<=km&&r.end>=km&&r.tags[key]!=null).map(r=>r.tags[key]);
      bar.style.setProperty("--pos",slider.value/100+"%");
      readout.textContent=km.toFixed(3)+" km · "+([...new Set(values)].map(v=>key==="maxspeed"&&/^\d+(\.\d+)?$/.test(v)?v+" km/h":v).join(" / ")||"暂无标注");
    }
    const pins=[];
    if(stops?.length && stops.length*data.parts.reduce((n,p)=>n+p.length,0)<800000){
      for(const stop of stops){
        const p=stop.coordinate;
        if(!p)continue;
        const hits=[];
        data.parts.forEach((path,i)=>{
          let offset=0;
          path.forEach((q,j)=>{
            if(metres(q,p)<18)hits.push({i,offset,d:metres(q,p)});
            offset+=data.segmentLengths[i][j]||0;
          });
        });
        hits.sort((a,b)=>a.d-b.d);
        if(hits.length&&hits.every(h=>h.i===hits[0].i&&Math.abs(h.offset-hits[0].offset)<50))
          pins.push({...hits[0],name:stop.name});
      }
    }
    function paint(){
      const index=part.selectedIndex,length=data.lengths[index],key=field.value;
      bar.replaceChildren();
      for(const r of rows){
        if(r.component!==index||r.tags[key]==null||!length)continue;
        const mark=make("i","");
        const v=String(r.tags[key]).slice(0,80);
        mark.title=r.way+" · "+v;
        const height=key==="maxspeed"&&Number(v)>0?Math.min(100,Number(v)/3.5):70;
        Object.assign(mark.style,{left:r.start/length*100+"%",width:(r.end-r.start)/length*100+"%",height:height+"%",background:"hsl("+([...v].reduce((n,c)=>(n*31+c.charCodeAt(0))%135,0)%135+130)+" 58% 46%)"});
        bar.append(mark);
      }
      for(const pin of pins){
        if(pin.i!==index||!length)continue;
        const dot=make("b","");
        dot.style.left=pin.offset/10/length+"%";
        dot.title=pin.name+" · "+(pin.offset/1000).toFixed(2)+" km";
        dot.onclick=()=>{slider.value=pin.offset*10/length;read();jump.click();};
        bar.append(dot);
      }
      read();
    }
    slider.oninput=read;part.onchange=field.onchange=paint;
    jump.onclick=()=>{
      const i=part.selectedIndex,path=data.parts[i];
      let m=position()*1000;
      for(const [j,d] of data.segmentLengths[i].entries()){
        if(m<=d||j===path.length-2){
          const f=Math.min(1,m/(d||1)),a=path[j],b=path[j+1];
          state.map.setView([a[1]+(b[1]-a[1])*f,a[0]+(b[0]-a[0])*f],15);
          break;
        }
        m-=d;
      }
    };
    panel.append(part,field,bar,slider,readout,jump);
    parent.querySelector(".route-profile-summary").after(panel);
    paint();
  }
  function row(parent,label,value) {
    if (value==null || value==="") return;
    const item=document.createElement("div");item.className="route-profile-fact";
    const name=document.createElement("span");name.textContent=label;
    const text=document.createElement("span");text.textContent=String(value);
    if (["网络","运营方","所选轨道段 · 管理网络","所选轨道段 · 管理方"].includes(label)) globalThis.OperatorMarks?.mark(text, String(value));
    item.append(name,text);parent.append(item);
  }
  function mount(container,route,{stops=[],sourceNote="",trackTags={},lookupStops=null,onLoaded=null,signal=null}={}) {
    const token=++profileSequence;
    const details=document.createElement("details");details.className="global-route-profile";
    const summary=document.createElement("summary");summary.textContent=`线路剖面 · ${route.name||route.label||route.ref||route.id}`;
    const content=document.createElement("div");content.className="route-profile-content";
    const status=document.createElement("p");status.className="route-profile-status muted";status.textContent="展开后按关系编号读取线路几何。";
    const profile=document.createElement("div");profile.hidden=true;
    content.append(status,profile);details.append(summary,content);container.replaceChildren(details);
    let loading=false;
    details.addEventListener("toggle",async()=>{
      if(!details.open){if(activeProfileToken===token)activeProfileToken=0;return;}
      activeProfileToken=token;
      if(loading)return;
      loading=true;status.textContent="正在读取线路几何…";
      try{
        signal?.throwIfAborted();
        if(!details.isConnected)return;
        let data;
        try{
          if(route.tags?.["atlas:routeSource"]===source)data=await memberProfile(route,signal);
          else {
            try {data=await geometry(route,signal);}
            catch(error) {if(route.parts?.length||!details.isConnected||!details.open)throw error;data=await memberProfile(route,signal);}
          }
        }
        catch(error){
          if(!route.parts?.length)throw error;
          data=decode(route,{type:"Feature",id:relationNumber(route),properties:{label:route.name},
            geometry:{type:"MultiLineString",coordinates:route.parts}});
          data.local=true;
        }
        let stationData={stops,sourceNote};
        signal?.throwIfAborted();
        if(!data.memberTracks&&!stops.length&&lookupStops&&details.isConnected&&details.open&&
           (typeof AtlasPrefs==="undefined"||AtlasPrefs.value.mode==="online"))try{stationData=await lookupStops(route)||stationData;}catch{}
        if(signal?.aborted||!details.isConnected||!details.open||activeProfileToken!==token)return;
        summary.textContent="线路剖面 · "+data.label;
        status.hidden=true;profile.hidden=false;profile.replaceChildren();
        const summaryRow=document.createElement("div");summaryRow.className="route-profile-summary";
        summaryRow.textContent=(data.memberTracks?source+" · 轨道成员":data.local?"城市包":"OpenRailwayMap")+` · 轨迹合计 ${data.lengthKilometres.toFixed(1)} km · ${data.components} 个独立段`;
        profile.append(summaryRow);
        const geometryNote=document.createElement("p");geometryNote.className="route-profile-source muted";
        geometryNote.textContent=data.memberTracks?"逐段显示 OSM 轨道，含并行股道。合计长度不作运营里程。":"各段从零起算，方向以地图数据为准。灰色表示该处暂无属性。";profile.append(geometryNote);
        const scale=document.createElement("div");scale.className="route-profile-distance";
        data.lengths.forEach((length,index)=>{
          const segment=document.createElement("span");segment.title=`几何段 ${index+1} · ${length.toFixed(1)} km`;
          segment.style.flex=String(Math.max(length,.01));segment.setAttribute("aria-label",segment.title);scale.append(segment);
        });
        if(data.components>1 && data.components<=40)profile.append(scale);
        const citation=document.createElement("p");citation.className="route-profile-source muted";
        citation.textContent=[stationData.sourceNote,`关系 ${data.id}`].filter(Boolean).join(" · ");profile.append(citation);
        const routeTags=route.tags||{};
        fields.forEach(([label,key])=>row(profile,label,route[key]??routeTags[key]));
        if(data.memberTracks){
          const hit=data.memberTracks.findIndex(row=>row.id===trackTags["atlas:osm"]);
          if(hit>=0)data.selectedPart=hit;
        }
        const mapped=[
          ["所选轨道段 · 管理网络",trackTags.network],["所选轨道段 · 管理方",trackTags.operator],
          ["所选轨道段 · 限速",trackTags.maxspeed],["所选轨道段 · 轨距",trackTags.gauge],
          ["所选轨道段 · 供电",trackTags.electrified],["所选轨道段 · 电压",trackTags.voltage],
          ["所选轨道段 · 桥隧",[trackTags.bridge?`桥梁 ${trackTags.bridge}`:"",trackTags.tunnel?`隧道 ${trackTags.tunnel}`:""].filter(Boolean).join(" · ")]
        ];
        mapped.forEach(([label,value])=>row(profile,label,value));
        if(stationData.stops?.length){
          const heading=document.createElement("strong");heading.className="route-profile-stops-title";
          heading.textContent=`有序站点 · ${stationData.stops.length}`;profile.append(heading);
          const list=document.createElement("div");list.className="route-profile-stops";
          stationData.stops.forEach((stop,index)=>{
            const item=document.createElement("button");item.type="button";
            item.onclick=()=>{const p=pointToLatLng(stop.coordinate);if(p)state.map.setView(p,15);};
            item.title=`${index+1}. ${stop.name||"未命名站点"}`;
            item.textContent=`${index+1} ${stop.name||"未命名站点"}`;list.append(item);
          });
          profile.append(list);
        }else{
          const missing=document.createElement("p");missing.className="muted";
          if(["railway","tracks"].includes(route.tags?.route)){
            missing.textContent="轨道关系不指定列车停站。";
          }else{
            const read=document.createElement("button");read.type="button";read.textContent="查询沿线停站";
            read.onclick=async()=>{
              read.disabled=true;read.textContent="正在读取…";
              try{
                const stops=await calls(route,signal);if(!details.isConnected||signal?.aborted)return;
                missing.textContent=stops.length?"OSM 停靠顺序 · "+stops.length+" 项，实际停靠请核对当日时刻表。":"此关系未提供停靠顺序。";
                const strip=document.createElement("div");strip.className="route-profile-stops";
                for(const [i,s] of stops.entries()){
                  const b=document.createElement("button");b.type="button";b.textContent=(i+1)+" "+s.name;
                  b.disabled=!s.coordinate;
                  b.onclick=()=>{const ll=L.latLng(s.coordinate[1],s.coordinate[0]);state.map.setView(ll,15);
                    RailMapLayers.inspect(s.name,{railway:"station","atlas:osm":s.id},true,ll)};
                  strip.append(b);
                }
                missing.after(strip);
              }catch(e){read.disabled=false;read.textContent="重查停靠顺序";read.title=e.message;}
            };
            missing.append(read);
          }
          profile.append(missing);
        }
        const unavailable=document.createElement("p");unavailable.className="route-profile-source muted";
        unavailable.textContent="高程、信号和未载入区段不作推测。";profile.append(unavailable);
        const link=document.createElement("a");link.href=`https://www.openstreetmap.org/relation/${relationNumber(route)}`;
        link.target="_blank";link.rel="noopener";link.textContent="查看 OSM 关系";profile.append(link);
        if(details.isConnected&&details.open&&activeProfileToken===token){
          const rows=(onLoaded?.(data)||[]).filter(r=>attributes.some(([,key])=>r.tags[key]!=null));
          drawProfile(profile,data,rows,stationData.stops);
          const heading=document.createElement("strong");heading.className="route-profile-stops-title";
          heading.textContent=(data.memberTracks?"有属性的轨道成员":"当前地图覆盖的属性区间")+" · "+rows.length;profile.append(heading);
          if(rows.length){
            const list=document.createElement("div");list.className="route-profile-intervals";
            rows.forEach(interval=>{
              const item=document.createElement("div");item.className="route-profile-interval";
              const facts=[["网络",interval.tags.network],["管理方",interval.tags.operator],["限速",interval.tags.maxspeed],["轨距",interval.tags.gauge],["供电",interval.tags.electrified],
                ["电压",interval.tags.voltage],["桥梁",interval.tags.bridge],["隧道",interval.tags.tunnel]].filter(([,v])=>v);
              item.textContent=`段 ${interval.component+1} · ${interval.start.toFixed(3)}–${interval.end.toFixed(3)} km · ${facts.map(([k,v])=>`${k} ${v}`).join(" · ")||"线路属性未标注"}`;
              globalThis.OperatorMarks?.mark(item,interval.tags.operator || interval.tags.network);
              item.title=interval.way;list.append(item);
            });profile.append(list);
          }else{
            const missing=document.createElement("p");missing.className="muted";
            missing.textContent="当前已载入地图中没有可唯一映射到此关系的区段属性。";profile.append(missing);
          }
        }
      }catch(error){status.hidden=false;status.textContent=`线路资料暂不可用：${error.message}`;}
      finally{loading=false;}
    });
  }
  return {mount,geometry,relationsFrom,intervals,tracks,routes,closest,memberProfile,journeyProfile,calls};
})();
