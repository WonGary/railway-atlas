(() => {
"use strict";
const $=id=>document.getElementById(id), read=id=>JSON.parse($(id).textContent);
const terrain=read("geo"), catalog=read("data"), network=read("tracks"), api=RailCorridors.create(catalog);
const arc=$("map"), ctx=arc.getContext("2d"), view=$("viewport");
const land=new Image(), backdrop=document.createElement("canvas");
let w=1,h=1,ratio=1,cx=0,cy=0,scale=1,baseZoom=1,zoom=1,still=true,follow=false;
let current,trip,route,legs,callXY,from,to,elapsed=0,length=0,duration=0,frame=0,playing=false,previous=0,mark,stationTargets=[],timer;
let lastCall=-1;
const font='"PingFang SC","Microsoft YaHei",system-ui,sans-serif';
const clip=(v,lo,hi)=>Math.max(lo,Math.min(hi,v));
const fmt=new Intl.NumberFormat("zh-CN",{maximumFractionDigits:1});
const minute=m=>String(Math.floor(m/60)%24).padStart(2,"0")+":"+String(Math.floor(m)%60).padStart(2,"0");
const span=m=>(m>=60?Math.floor(m/60)+" 小时 ":"")+(m%60?Math.floor(m%60)+" 分":"");
const tag=(name,content,css)=>{const el=document.createElement(name);el.textContent=content;if(css)el.className=css;return el};
const merc=lat=>Math.asinh(Math.tan(lat*Math.PI/180))*180/Math.PI;
const project=([y,x])=>[x,merc(y)];
const km=(a,b)=>111.195*Math.hypot(a[0]-b[0],(a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));
const toScreen=([x,y])=>[w/2+(x-cx)*scale,h/2-(y-cy)*scale];
const dateClock=(day,m)=>new Date(Date.parse(day+"T00:00Z")+m*60000).toISOString().replace('T',' ').slice(0,16);
const terse=s=>s.slice(5).replace("-","/");
const callTime=(text,day)=>text.startsWith(day)?text.slice(11):terse(text);
const small=w=>w<650;
const startDefault=api.entries.find(r=>r.train==="001Х");
const areas=Object.entries(api.countries);
const mapLayers=new Map();
function alertUser(s){
  clearTimeout(timer);$("notice").hidden=false;$("notice").textContent=s;
  timer=setTimeout(()=>$("notice").hidden=true,3200);
}
function runFor(entry,day){return api.board(entry.fromKey).rows.find(x=>x.train===entry.train&&x.day===day&&x.line===entry.line)}
let stationMode=false;
function setMode(on){
  stationMode=on;
  $("stationMode").setAttribute("aria-pressed",String(on));
  $("numberMode").setAttribute("aria-pressed",String(!on));
  $("filter").placeholder=on?"站名或城市":"车次、车站或城市";
  choices();
}
function showPicker(){
  stop();
  $("country").value="";$("filter").value="";setMode(false);$("finder").showModal();
  $("results").scrollTop=0;
}
function choices(){
  const cc=$("country").value,query=$("filter").value.trim(),box=$("results");
  if(stationMode){
    const hits=(query?api.search(query):api.pins).filter(p=>!cc||cc===p.country);
    hits.sort((a,b)=>a.country.localeCompare(b.country)||a.name.localeCompare(b.name,"zh-CN"));
    $("hints").textContent=hits.length?hits.length+" 座车站 · 点站查看日期和经停列车":"没有对应车站，请换站名或国家。";
    box.replaceChildren();
    for(const p of hits){
      const btn=tag("button","","option station-option");
      btn.dataset.stop=p.code;
      btn.append(tag("span",p.name),tag("small",api.countries[p.country]+" · "+p.english+" · "+p.local),tag("span","查站牌 →","leave"));
      btn.onclick=()=>{$("finder").close();openStationKey(p.code)};
      box.append(btn);
    }
    box.scrollTop=0;return;
  }
  const list=api.entries.filter(row=>(!cc||row.codes.includes(cc))&&api.match(row.id,query));
  $("hints").textContent=list.length?list.length+" 个车次号 · 出发时间按始发站铁路时钟显示":"没有该车次的快照，试试其他站名或国家。";
  box.replaceChildren();
  for(const entry of list){
    const button=tag("button","","option");button.dataset.train=entry.train;
    button.append(tag('strong',entry.train),tag('span',entry.head+" → "+entry.to),tag('span',entry.start.slice(11),'leave'),
      tag('small',(entry.beyond?"区间 · ":"")+entry.countries+" · "+(entry.days.length>3?entry.days.length+" 天":entry.days.map(v=>v.slice(5).replace("-","/")).join("、"))));
    button.onclick=()=>{$("finder").close();loadTrip(entry);window.scrollTo(0,0)};
    box.append(button);
  }
}
function options(el,items,value){
  el.replaceChildren(...items.map(([name,id])=>new Option(name,id)));
  el.value=String(value);
}
function loadTrip(entry,first=0,last=entry.calls.length-1,day=entry.days[0]){
  current=entry;from=first;to=last;
  const c=entry.calls;
  options($("origin"),c.slice(0,-1).map((r,i)=>[r.name,i]),from);
  dates(day);build();
}
function dates(day){
  const stamps=current.days.map(d=>[runFor(current,d).calls[from].departure.slice(0,10),d]);
  options($("date"),stamps,day);
}
function build(){
  stop();
  trip=runFor(current,$("date").value);
  const start=trip.calls[from],finish=trip.calls[to],day=start.departure.slice(0,10);
  options($("destination"),trip.calls.slice(from+1).map((r,i)=>[r.name,from+1+i]),to);
  route=api.journey(network,trip.id,start.key,day,from,to);
  const first=route.stops[0].departure,last=route.stops.at(-1).arrival;
  duration=(last-first)*60;elapsed=0;length=0;lastCall=-1;
  const run=trip.calls.slice(from,to+1);
  const partial=!!trip.beyond||from!==0||to!==trip.calls.length-1;
  const areas=[...new Set(run.map(c=>catalog.countries[c.cc]))];
  route.countriesShown=new Set(areas);
  $("number").textContent=trip.train;
  $("scope").textContent=partial?"区间模拟":areas.length>1?"跨境":"国内";
  $("endpoint").replaceChildren(tag("span",start.name)," → ",tag("span",finish.name));
  $("area").textContent=areas.join("  →  ");
  $("duration").textContent="用时 "+span(last-first);
  $("count").textContent=run.length+" 站";
  $("mapTitle").textContent=trip.train;
  $("infoId").textContent=trip.train+" · "+trip.head+" → "+(trip.beyond||trip.to);
  $("infoSource").textContent=(trip.operator?"承运信息 "+trip.operator+"。":"该记录没有单独核实承运公司。")+route.source.note+
    (trip.untimed.length?" 另有 "+trip.untimed.length+" 个无时刻的边境标记，不列入停站。":"");
  $("originLink").href=trip.url;
  $("originLink").textContent="查哈铁 "+trip.day+" 始发站原表 ↗";
  const changes=new Set(run.map(r=>r.zone));
  $("caution").textContent=[trip.beyond?"原车往"+trip.beyond+"，本例只到"+trip.to+"。":"",
    changes.size>1?"跨铁路时区 · 播放时钟固定为上车站 "+route.clockLabel+"。":""].join("");
  $("dep").textContent=terse(start.departure)+" 开";
  $("arr").textContent=terse(finish.arrival)+" 到"+(changes.size>1?" "+finish.zone:"");
  $("seek").max=duration;
  legs=route.legs.map((track,i)=>{
    const prefix=[0],begin=length;
    for(let j=1;j<track.length;j++)prefix.push(prefix[j-1]+km(track[j-1],track[j]));
    length+=prefix.at(-1);
    const points=track.map(project);
    return {points,prefix,begin,length:prefix.at(-1),i,
      dep:(route.stops[i].departure-first)*60,arr:(route.stops[i+1].arrival-first)*60};
  });
  callXY=route.stops.map(s=>project(s.coordinate));
  const coords=legs.flatMap(v=>v.points);let x1=Infinity,x2=-Infinity,y1=Infinity,y2=-Infinity;
  for(const [x,y]of coords){x1=Math.min(x1,x);x2=Math.max(x2,x);y1=Math.min(y1,y);y2=Math.max(y2,y)}
  route.bounds=[x1,y1,x2,y2];
  $("stops").replaceChildren();
  for(let i=0;i<run.length;i++){
    const r=run[i],el=tag("button","","call"),info=tag("span",""),times=tag('time','');
    const label=i===0?"始发":i===run.length-1?"到达":"经停";
    el.dataset.station=r.key;
    info.append(tag("b",r.name),tag("small",r.local));
    const at=i===run.length-1?r.arrival:r.departure;
    const stamp=callTime(at,day);
    times.append(document.createTextNode(stamp+(i===run.length-1?" 到":" 开")));
    const other=i>0&&i<run.length-1?callTime(r.arrival,day)+" 到 · 停 "+r.minutes+" 分":catalog.countries[r.cc];
    times.append(tag("small",other+(changes.size>1?" · "+r.zone:"")));
    el.append(tag('i','','track'),info,times);
    el.title="定位到"+r.name+" · "+label;
    el.onclick=()=>{jump(i);if(window.innerWidth<=760)view.scrollIntoView({block:"center"})};
    $("stops").append(el);
  }
  $("stops").scrollTop=0;
  const back=returnRoute();
  $("reverse").disabled=!back;
  $("reverse").title=back?"下一趟反向示例 · "+back.other.train+" · "+back.departure:"快照未收录到达后可选的返程";
  $("reverse").setAttribute("aria-label",$("reverse").title);
  clearTimeout(timer);$("notice").hidden=true;
  follow=false;zoom=1;mark=null;resize();update(0);stop();
}
function returnRoute(){
  // Compare both times on the platform where the passenger changes trains.
  // The return train may have left its original station on an earlier date.
  const a=trip.calls[from].key,b=trip.calls[to].key,candidates=[];
  const arrival=trip.calls[to].arrival;
  for(const other of api.entries){
    if(other.line!==trip.line)continue;
    const i=other.calls.findIndex(t=>t.key===b),j=other.calls.findIndex(t=>t.key===a);
    if(i<0||j<=i)continue;
    for(const day of other.days){
      const departure=runFor(other,day).calls[i].departure;
      if(departure>arrival)candidates.push({other,i,j,day,departure});
    }
  }
  return candidates.sort((a,b)=>a.departure.localeCompare(b.departure))[0];
}
function reverse(){
  const back=returnRoute();if(!back)return;
  loadTrip(back.other,back.i,back.j,back.day);
  alertUser("反向示例 "+back.other.train+" · "+back.departure+" 开");
}
function segmentAt(t){
  let index=legs.findIndex(l=>t<l.arr);
  if(index<0)return {xy:callXY.at(-1),distance:length,index:callXY.length-1,arrived:true};
  const l=legs[index];
  if(t<l.dep)return {xy:callXY[index],distance:l.begin,index,dwell:true};
  const d=(t-l.dep)/(l.arr-l.dep)*l.length;
  let lo=0,hi=l.prefix.length-1;
  while(hi>lo+1){const m=(lo+hi)>>1;if(l.prefix[m]<=d)lo=m;else hi=m}
  const f=(d-l.prefix[lo])/(l.prefix[hi]-l.prefix[lo]),a=l.points[lo],b=l.points[hi];
  return {xy:[a[0]+(b[0]-a[0])*f,a[1]+(b[1]-a[1])*f],distance:l.begin+d,index,heading:Math.atan2(a[1]-b[1],b[0]-a[0])};
}
function update(t){
  elapsed=clip(t,0,duration);
  const data=segmentAt(elapsed),i=data.index,s=route.stops[i],n=route.stops[i+1];
  const now=route.stops[0].departure+elapsed/60,day=dateClock(route.serviceDate,now);
  const perc=elapsed/duration*100;
  $("clock").textContent=minute(now);$("zone").textContent=day.slice(5,10)+" · "+route.clockLabel;
  if(data.arrived){$("movement").textContent="已到达 "+s.name;$("phase").textContent="本段旅行结束"}
  else if(data.dwell){$("movement").textContent=s.name+" · 停站中";$("phase").textContent=Math.ceil(s.departure-now)+" 分钟后发车"}
  else{
    $("movement").textContent=(elapsed===0?"从 ":"")+s.name+" → "+n.name;
    const remain=Math.max(1,Math.ceil(n.arrival-now));
    $("phase").textContent="距下一站约 "+span(remain)+" · "+fmt.format(Math.max(0,legs[i].begin+legs[i].length-data.distance))+" km";
  }
  $("percent").textContent=Math.floor(perc)+"%";
  $("distance").textContent=small(w)?fmt.format(data.distance)+" km":fmt.format(data.distance)+" / "+fmt.format(length)+" km";
  $("seek").value=String(elapsed);$("seek").style.setProperty("--played",perc+"%");
  $("seek").setAttribute("aria-valuetext",day+" "+$("movement").textContent);
  if(lastCall!==i){
    lastCall=i;
    [...$("stops").children].forEach((el,j)=>{
      el.classList.toggle("passed",j<i);el.setAttribute("aria-current",String(j===i));
    });
    const list=$("stops"),item=list.children[i];
    if(window.innerWidth>760){
      const pos=item.getBoundingClientRect().top-list.getBoundingClientRect().top;
      if(pos<0||pos+item.offsetHeight>list.clientHeight)list.scrollTop+=pos-list.clientHeight/3;
    }
  }
  mark=data;
  if(follow){[cx,cy]=data.xy;still=false}
  draw();
  $("next").disabled=data.arrived;
  $("back").disabled=elapsed===0;
  if(elapsed>=duration)stop();
}
function stop(){
  playing=false;cancelAnimationFrame(frame);previous=0;
  $("start").querySelector("use").setAttribute("href","#play");
  $("start").querySelector("span").textContent=elapsed>=duration?"再走一次":elapsed>0?"继续旅行":"开始旅行";
}
function toggle(){
  if(playing){stop();return}
  if(elapsed>=duration)update(0);
  playing=true;$("start").querySelector("use").setAttribute("href","#pause");
  $("start").querySelector("span").textContent="暂停";
  previous=performance.now();
  function tick(ms){
    if(!playing)return;
    // Ignore hidden-tab time. Use elapsed time instead of assuming a frame rate.
    update(elapsed+Math.min(0.5,Math.max(0,ms-previous)/1000)*Number($("speed").value));
    previous=ms;if(playing)frame=requestAnimationFrame(tick);
  }
  frame=requestAnimationFrame(tick);
}
function jump(i){
  i=clip(i,0,route.stops.length-1);const s=route.stops[i];
  const t=((s.arrival??s.departure)-route.stops[0].departure)*60;
  if(!follow&&zoom!==1){cx=callXY[i][0];cy=callXY[i][1];still=false}
  update(t);stop();
}
function skip(step){
  if(step<0){
    const i=route.stops.findLastIndex(s=>((s.arrival??s.departure)-route.stops[0].departure)*60<elapsed-1);
    jump(Math.max(0,i));
  }else jump(Math.min(callXY.length-1,mark.index+1));
}
function resize(){
  w=view.clientWidth;h=view.clientHeight;
  ratio=Math.min(2,window.devicePixelRatio||1);
  for(const c of [arc,backdrop]){c.width=Math.round(w*ratio);c.height=Math.round(h*ratio)}
  if(!route||!w||!h)return;
  const [x1,y1,x2,y2]=route.bounds,side=small(w)?112:177,v=small(w)?120:182;
  baseZoom=Math.min((w-side)/Math.max(.1,x2-x1),(h-v)/Math.max(.1,y2-y1));
  zoom=1;cx=(x1+x2)/2+(small(w)?16:20)/baseZoom;cy=(y1+y2)/2+9/baseZoom;scale=baseZoom;
  if(follow&&mark){zoom=followZoom();[cx,cy]=mark.xy;scale=baseZoom*zoom}
  updateMapTools();cacheLayers();still=false;
  if(mark)draw();
}
function cacheLayers(){
  if(mapLayers.size)return;
  const line=(coords,p)=>{coords.forEach(([x,y],i)=>i?p.lineTo(x,-y):p.moveTo(x,-y))};
  for(const segment of terrain.water){
    const water=new Path2D();for(const ring of segment){line(ring,water);water.closePath()}
    if(!mapLayers.has("water"))mapLayers.set("water",[]);mapLayers.get("water").push(water);
  }
  for(const [name,paths]of [["rivers",terrain.rivers],["borders",terrain.frontiers.map(v=>v[1])]]){
    const data=new Path2D();for(const coords of paths)line(coords,data);mapLayers.set(name,data);
  }
}
function world(c){
  c.setTransform(ratio*scale,0,0,ratio*scale,ratio*(w/2-cx*scale),ratio*(h/2+cy*scale));
}
function background(){
  const c=backdrop.getContext("2d");
  c.setTransform(ratio,0,0,ratio,0,0);c.fillStyle="#f2f2e6";c.fillRect(0,0,w,h);
  world(c);
  const [l,b,r,t]=terrain.bounds;
  if(land.complete&&land.naturalWidth)c.drawImage(land,l,-t,r-l,t-b);
  c.fillStyle="#b9dadc";for(const path of mapLayers.get("water"))c.fill(path,"evenodd");
  c.lineWidth=1.1/scale;c.strokeStyle="#a0c7cd";c.stroke(mapLayers.get("rivers"));
  c.lineWidth=1.3/scale;c.strokeStyle="#9d9e87";c.setLineDash([5/scale,3/scale]);c.stroke(mapLayers.get("borders"));c.setLineDash([]);
  c.setTransform(ratio,0,0,ratio,0,0);
  function name(x,y,text,color,style){
    const pt=toScreen([x,y]);if(pt[0]<15||pt[0]>w-15||pt[1]<16||pt[1]>h-10)return;
    c.textAlign="center";c.textBaseline="middle";c.font=style+" "+font;
    c.lineWidth=3;c.strokeStyle="#f9f8f488";c.strokeText(text,...pt);
    c.fillStyle=color;c.fillText(text,...pt);
  }
  const names=terrain.names.filter(([s])=>!small(w)||scale>35||route.countriesShown.has(s));
  for(const [s,x,y]of names)name(x,y,[...s].join(" "),"#88917c","620 "+(small(w)?12:16)+"px");
  for(const [s,x,y]of terrain.waters)if(scale>37||["里海","黑海"].includes(s))name(x,y,s,"#508d9b","500 12px");
  still=true;
}
function line(c,points,last){
  const start=toScreen(points[0]);c.beginPath();c.moveTo(...start);
  let a=start;
  for(let i=1;i<points.length;i++){
    const pt=toScreen(points[i]);
    if(i===points.length-1||Math.abs(a[0]-pt[0])+Math.abs(a[1]-pt[1])>=.65){
      c.lineTo(...pt);a=pt;
    }
  }
  if(last)c.lineTo(...toScreen(last));
}
function dot(x,y,r,fill,stroke,sw){
  ctx.beginPath();ctx.arc(x,y,r,0,Math.PI*2);ctx.fillStyle=fill;ctx.fill();
  if(stroke){ctx.lineWidth=sw;ctx.strokeStyle=stroke;ctx.stroke()}
}
function draw(){
  if(!route||!mark||!w||!h)return;
  if(!still)background();
  ctx.setTransform(ratio,0,0,ratio,0,0);ctx.drawImage(backdrop,0,0,w,h);
  ctx.lineJoin="round";ctx.lineCap="round";
  for(const l of legs){
    line(ctx,l.points);
    ctx.strokeStyle="#ffffffea";ctx.lineWidth=small(w)?6:8;ctx.stroke();
    ctx.strokeStyle="#097566";ctx.lineWidth=small(w)?3:4.5;ctx.stroke();
    if(mark.index>=l.i){
      if(mark.index===l.i){
        const visible=mark.distance-l.begin;
        let hi=0;while(hi+1<l.prefix.length&&l.prefix[hi+1]<=visible)hi++;
        line(ctx,l.points.slice(0,hi+1),mark.xy);
      }
      ctx.strokeStyle="#d35629";ctx.lineWidth=small(w)?3.2:4.7;ctx.stroke();
    }
  }
  const [mx,my]=toScreen(mark.xy);
  const places=callXY.map((pos,i)=>({pos:toScreen(pos),i,name:route.stops[i].name}));
  const last=places.length-1;
  const seen=[[w-65,1,w,small(w)?161:196],[0,0,Math.min(210,w-66),small(w)?47:59],[w-221,h-21,w,h],[0,h-42,100,h]];
  const targets=[];
  for(const {i,pos:[x,y]} of places){
    const edge=i===0||i===last;
    const crowded=places.length>17&&zoom<2.5;
    const featured=edge||i===mark.index||i===mark.index+1;
    const r=edge?6:crowded&&!featured?2:small(w)?3:4;
    if(x<0||x>w||y<0||y>h)continue;
    if(!crowded||featured)dot(x,y,r+1,"#ffffff","#ffffff",2);
    dot(x,y,r,edge?"#123f39":"#ffffff",i<mark.index?"#b74b29":"#086756",crowded&&!featured?1.25:1.9);
    seen.push([x-r-2,y-r-2,x+r+2,y+r+2]);targets.push([x-9,y-9,x+9,y+9,i]);
  }
  seen.push([mx-14,my-14,mx+14,my+14]);
  const importance=({i})=>i===0||i===last?0:i===mark.index||i===mark.index+1?1:
    ["TRZ","SYM","SMK","KAR","ORS","SAM","AKT","TST","PEN","KYZ"].includes(route.stops[i].stationKey)?2:3;
  for(const s of [...places].sort((a,b)=>importance(a)-importance(b))){
    const [x,y]=s.pos;if(x<0||x>w||y<0||y>h)continue;
    const edge=s.i===0||s.i===last;
    if(zoom<1.45&&importance(s)===3&&(small(w)||places.length>16))continue;
    const fs=small(w)?(edge?13:11):(edge?15:13);
    ctx.font=(edge?700:570)+" "+fs+"px "+font;
    const tw=ctx.measureText(s.name).width,th=fs+4;
    const options=[[0,-27],[0,27],[tw/2+20,0],[-tw/2-20,0],[tw/2+3,-27],[-tw/2-3,-27],[tw/2+3,27],[-tw/2-3,27]];
    if(edge)options.push([-tw/2-16,-33],[tw/2+16,33],[0,-43],[0,43],[tw/2+18,-43],[-tw/2-18,43]);
    if(s.i===last||x>w-80)options.unshift([-tw/2+8,28],[-tw/2+8,-28]);
    if(x<65)options.unshift([tw/2-12,28],[tw/2-12,-28]);
    for(const [dx,dy]of options){
      const tx=clip(x+dx,tw/2+12,w-tw/2-12),ty=y+dy;
      const box=[tx-tw/2-8,ty-th/2-5,tx+tw/2+8,ty+th/2+5];
      if(ty<th/2+5||ty>h-th/2-4||seen.some(p=>!(box[0]>p[2]||box[2]<p[0]||box[1]>p[3]||box[3]<p[1])))continue;
      if(edge){
        ctx.save();ctx.fillStyle="#0d3944";ctx.shadowBlur=9;ctx.shadowColor="#13363c38";ctx.shadowOffsetY=2;
        ctx.beginPath();ctx.roundRect(tx-tw/2-7,ty-th/2-4,tw+14,th+8,7);ctx.fill();ctx.restore();
      }
      ctx.textAlign="center";ctx.textBaseline="middle";
      if(!edge){ctx.lineWidth=4;ctx.strokeStyle="#faf9f1";ctx.strokeText(s.name,tx,ty)}
      ctx.fillStyle=edge?"#fffef9":"#243f43";ctx.fillText(s.name,tx,ty);
      seen.push(box);targets.push([...box,s.i]);break;
    }
  }
  stationTargets=targets;
  dot(mx,my,16,"#d75b2830");dot(mx,my,10,"#d45323","#ffffff",2.8);
  ctx.save();ctx.translate(mx,my);if(!mark.arrived&&!mark.dwell){
    ctx.rotate(mark.heading||0);ctx.beginPath();ctx.moveTo(5.4,0);ctx.lineTo(-4,4.4);ctx.lineTo(-2,0);ctx.lineTo(-4,-4.4);ctx.closePath();ctx.fillStyle="white";ctx.fill();
  }else dot(0,0,3.8,"white");ctx.restore();
  const width=scale/(111.195*Math.cos(Math.atan(Math.sinh(cy*Math.PI/180))));
  const dist=[.1,.2,.5,1,2,5,10,20,50,100,200,500,1000].filter(v=>v*width<78).at(-1)||.1;
  ctx.font="550 10px "+font;ctx.textAlign="left";ctx.fillStyle="#395957";ctx.fillText(dist+" km",15,h-24);
  ctx.lineWidth=1.5;ctx.strokeStyle="#395957";ctx.beginPath();ctx.moveTo(15,h-18);ctx.lineTo(15,h-14);
  ctx.lineTo(15+dist*width,h-14);ctx.lineTo(15+dist*width,h-18);ctx.stroke();
}
function followZoom(){return clip((small(w)?4.3:7.5)*w/length*18,2.5,13)}
function updateMapTools(){
  $("follow").setAttribute("aria-pressed",String(follow));$("chase").setAttribute("aria-pressed",String(follow));
  $("zoomIn").disabled=zoom>=48;$("zoomOut").disabled=zoom<=1;
}
function changeScale(factor,x=w/2,y=h/2){
  const z=clip(zoom*factor,1,48);
  const old=scale;
  scale=baseZoom*z;zoom=z;
  if(!follow){cx+=(x-w/2)*(1/old-1/scale);cy-=(y-h/2)*(1/old-1/scale)}
  else [cx,cy]=mark.xy;
  still=false;updateMapTools();draw();
}
function chase(){
  follow=!follow;
  if(follow){[cx,cy]=mark.xy;zoom=followZoom();scale=baseZoom*zoom;still=false}
  updateMapTools();draw();
}
let pan;
arc.onpointerdown=e=>{
  arc.setPointerCapture(e.pointerId);pan={id:e.pointerId,x:e.clientX,y:e.clientY,cx,cy};arc.classList.add("dragging");
};
arc.onpointermove=e=>{
  if(pan?.id!==e.pointerId)return;
  const dx=e.clientX-pan.x,dy=e.clientY-pan.y;
  if(Math.hypot(dx,dy)<4&&!pan.drag)return;
  follow=false;pan.drag=true;updateMapTools();
  cx=clip(pan.cx-dx/scale,terrain.bounds[0],terrain.bounds[2]);
  cy=clip(pan.cy+dy/scale,terrain.bounds[1],terrain.bounds[3]);
  still=false;draw();
};
arc.onpointerup=e=>{
  if(!pan?.drag&&pan?.id===e.pointerId){
    const r=arc.getBoundingClientRect(),x=e.clientX-r.left,y=e.clientY-r.top;
    const target=stationTargets.find(([x0,y0,x1,y1])=>x0<=x&&x<=x1&&y0<=y&&y<=y1);
    if(target){jump(target[4]);openStation(target[4])}
  }
  pan=null;arc.classList.remove("dragging");
};
arc.onpointercancel=()=>{pan=null;arc.classList.remove("dragging")};
arc.ondblclick=e=>changeScale(1.6,e.offsetX,e.offsetY);
arc.addEventListener('wheel',e=>{e.preventDefault();changeScale(e.deltaY>0?.82:1.22,e.offsetX,e.offsetY)},{passive:false});
function openStation(index){
  const k=route.stops[index].stationKey;
  const call=trip.calls[index+from],plan=(call.departure||call.arrival).slice(0,10);
  openStationKey(k,plan);
}
function openStationKey(k,plan){
  const board=api.board(k);
  const title=$("boardName"),sub=$("boardCaption"),date=$("boardDate"),rows=$("boardRows");
  title.textContent=board.name;
  sub.textContent=board.english+" · "+board.country+" · 铁路时钟 "+board.zone;
  const chosen=plan || board.rows.find(r=>!r.terminal)?.date || board.dates[0];
  options(date,board.dates.map(d=>[d,d]),chosen);
  function render(){
    rows.replaceChildren();
    const show=board.rows.filter(r=>r.date===date.value);
    if(!show.some(r=>!r.terminal))rows.append(tag("p","此日只收录到达或区间止点，可从始发站查看。","terminal-note"));
    for(const r of show){
      const b=tag("button","","option");b.dataset.boardTrain=r.train;
      const headline=r.terminal?"从"+r.head+"到达":r.beyond?"本段至"+r.to:"往"+r.to;
      const action=r.terminal?"回到始发站":"从本站上车";
      b.append(tag("strong",r.when),tag("span",r.train+" · "+headline),tag("small",
        r.day+" 始发"+(r.beyond?" · 原车往"+r.beyond:"")+(r.operator?" · "+r.operator:"")),tag("span",action,"leave"));
      b.onclick=()=>{
        $("station").close();
        const entry=api.entries.find(v=>v.ids.includes(r.id));
        loadTrip(entry,r.terminal?0:r.index,r.calls.length-1,r.day);
        window.scrollTo(0,0);
      };
      rows.append(b);
    }
  }
  date.onchange=render;render();$("station").showModal();rows.scrollTop=0;
}
for(const [k,name]of areas)$("country").add(new Option(name,k));
$("country").onchange=choices;$("filter").oninput=choices;$("choose").onclick=showPicker;
$("stationMode").onclick=()=>setMode(true);$("numberMode").onclick=()=>setMode(false);
$("guide").onclick=()=>{stop();$("manual").showModal()};
document.querySelectorAll(".dismiss").forEach(b=>b.onclick=()=>b.closest("dialog").close());
document.querySelectorAll("dialog").forEach(d=>d.onclick=e=>{
  if(e.target===d){const b=d.getBoundingClientRect();if(e.clientX<b.left||e.clientX>b.right||e.clientY<b.top||e.clientY>b.bottom)d.close()}
});
$("reverse").onclick=reverse;
$("origin").onchange=()=>{from=+$("origin").value;if(to<=from)to=trip.calls.length-1;dates(trip.day);build()};
$("destination").onchange=()=>{to=+$("destination").value;build()};
$("date").onchange=build;
$("start").onclick=toggle;
$("back").onclick=()=>skip(-1);$("next").onclick=()=>skip(1);
$("seek").oninput=e=>{update(Number(e.target.value));stop()};
$("follow").onclick=$("chase").onclick=chase;
$("zoomIn").onclick=()=>changeScale(1.5);$("zoomOut").onclick=()=>changeScale(1/1.5);
$("fit").onclick=()=>{follow=false;resize()};
document.addEventListener("visibilitychange",()=>{if(document.hidden)stop()});
window.addEventListener("keydown",e=>{
  if(document.querySelector("dialog[open]")||e.target.closest("select,input,button,a")||e.altKey||e.ctrlKey||e.metaKey)return;
  if(e.code==="Space"){e.preventDefault();toggle()}
  if(e.code==="ArrowRight"||e.code==="ArrowLeft"){e.preventDefault();skip(e.code==="ArrowRight"?1:-1)}
});
land.onload=()=>{still=false;draw()};land.src=terrain.image;
loadTrip(startDefault);
new ResizeObserver(()=>{if(w!==view.clientWidth||h!==view.clientHeight)resize()}).observe(view);
})();
