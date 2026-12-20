(() => {
  "use strict";
  const $=id=>document.getElementById(id), api=RailOffline, can=$("map"),ctx=can.getContext("2d");
  let catalog,manifest,rowsByID,pins=[],coarse=[],line=null,rev=0,selectedStation=null,frame=0,detailEpoch=0,timer,nearTiles=[];
  let z=4,x=.79,y=.40,W=1,H=1,strokes=[],markers=[],requestedKeys="",installed={cells:{},regions:{}};
  const xy=(lat,lon)=>[(lon+180)/360,(1-Math.asinh(Math.tan(Math.max(-85,Math.min(85,lat))*Math.PI/180))/Math.PI)/2],
    scale=()=>256*2**z,project=([a,b])=>[(a-x)*scale()+W/2,(b-y)*scale()+H/2],
    world=(a,b)=>[x+(a-W/2)/scale(),y+(b-H/2)/scale()];
  function msg(s){$("status").textContent=s}
  function button(text,act,parent){const b=document.createElement("button");b.type="button";b.textContent=text;b.onclick=act;parent.append(b);return b}
  function fit(box){
    const [s,w,n,e]=box,[a,b]=xy(n,w),[c,d]=xy(s,e);x=(a+c)/2;y=(b+d)/2;
    z=Math.max(2,Math.min(15,Math.log2(Math.min(W*.86/Math.max(.00001,c-a),H*.8/Math.max(.00001,d-b))/256)));
    queue();
  }
  function queue(){if(!frame)frame=requestAnimationFrame(draw);clearTimeout(timer);timer=setTimeout(getDetail,80)}
  function centreAt(p,level=14){[x,y]=xy(p[2],p[3]);z=level;selectedStation=p;queue()}
  function zoom(step,pt=[W/2,H/2]){const at=world(...pt);z=Math.max(2,Math.min(19,z+step));x=at[0]-(pt[0]-W/2)/scale();y=at[1]-(pt[1]-H/2)/scale();queue()}
  function linePaths(shapes){return shapes.map(s=>api.decode(s).map(p=>xy(...p)))}
  function draw(){
    frame=0;W=can.clientWidth;H=can.clientHeight;const d=Math.min(2,devicePixelRatio||1);
    if(can.width!==Math.round(W*d)||can.height!==Math.round(H*d)){can.width=Math.round(W*d);can.height=Math.round(H*d)}
    ctx.setTransform(d,0,0,d,0,0);ctx.clearRect(0,0,W,H);
    const css=getComputedStyle(document.documentElement),rail=css.getPropertyValue("--rail"),acc=css.getPropertyValue("--accent"),ink=css.getPropertyValue("--ink"),bg=css.getPropertyValue("--bg");
    const bounds=[...world(-8,-8),...world(W+8,H+8)],vis=(b)=>b[2]>=bounds[0]&&b[0]<=bounds[2]&&b[3]>=bounds[1]&&b[1]<=bounds[3];
    strokes=[];markers=[];ctx.lineCap="round";ctx.lineJoin="round";
    function plot(paths,color,width,id){
      ctx.strokeStyle=color;ctx.lineWidth=width;ctx.beginPath();
      for(const path of paths){let prev;for(const p of path){const a=project(p);if(!prev){ctx.moveTo(...a)}else{ctx.lineTo(...a);
        if(id&&Math.max(prev[0],a[0])>=-7&&Math.min(prev[0],a[0])<=W+7&&Math.max(prev[1],a[1])>=-7&&Math.min(prev[1],a[1])<=H+7)strokes.push([prev,a,id]);}prev=a;}}
      ctx.stroke();
    }
    for(const [id,box,parts] of coarse){if(vis(box))plot(parts,rail,line?.row[0]===id?1.5:1,id)}
    if(z>=9)for(const tile of nearTiles){
      for(const row of tile.rows){const b=[(tile.cx+row[5]/262144)/128,(tile.cy+row[6]/262144)/128,(tile.cx+row[7]/262144)/128,(tile.cy+row[8]/262144)/128];
        if(!vis(b)||z<12&&row[4])continue;let paths=tile.decoded.get(row[0]);
        if(!paths){let a=0,b=0,i=0,arr=[];const text=row[9];function delta(){let v=0,k=0,d;do{d=text.charCodeAt(i++)-63;v|=(d&31)<<k;k+=5}while(d>=32);return(v>>>1)^-(v&1)}
          while(i<text.length){a+=delta();b+=delta();arr.push([(tile.cx+a/262144)/128,(tile.cy+b/262144)/128])}paths=[arr];tile.decoded.set(row[0],paths);}
        const selected=line&&row[1]===line.row[1]; plot(paths,selected?acc:rail,selected?2.5:row[4]?1:1.5,row[1]||null);
      }
    }
    if(line){
      plot(line.render,acc,2.6,line.row[0]);const occupied=[];
      for(const p of [...line.stops,...line.connections]){
        const [a,b]=project(xy(p[2],p[3]));if(a<0||a>W||b<0||b>H)continue;
        ctx.beginPath();ctx.arc(a,b,p===selectedStation?5:3,0,Math.PI*2);ctx.fillStyle=bg;ctx.fill();ctx.strokeStyle=acc;ctx.lineWidth=1.5;ctx.stroke();markers.push([a,b,p]);
        if(p!==selectedStation&&occupied.some(([u,v])=>Math.abs(a-u)<45&&Math.abs(b-v)<16))continue;
        occupied.push([a,b]);ctx.font="12px system-ui";ctx.lineWidth=3;ctx.strokeStyle=bg;ctx.strokeText(p[1],a+5,b-4);ctx.fillStyle=ink;ctx.fillText(p[1],a+5,b-4);
      }
    }
  }
  async function getDetail(){
    if(!manifest||z<9){++detailEpoch;nearTiles=[];requestedKeys="";return}
    const [a,b]=world(0,0),[c,d]=world(W,H),keys=[];
    for(let j=Math.max(0,Math.floor(b*128));j<=Math.min(127,Math.floor(d*128));j++)for(let i=Math.max(0,Math.floor(a*128));i<=Math.min(127,Math.floor(c*128));i++)if(installed.cells[`${i}/${j}`])keys.push(`${i}/${j}`);
    const key=keys.join(";");if(key===requestedKeys)return;requestedKeys=key;const e=++detailEpoch;
    try{const tiles=await Promise.all(keys.map(async k=>{const [cx,cy]=k.split("/").map(Number),rows=await api.cell(k);return {cx,cy,rows:rows||[],decoded:new Map()}}));if(e===detailEpoch){nearTiles=tiles;queue()}}catch(err){if(e===detailEpoch)msg(err.message)}
  }
  async function show(id,p=null){
    const version=++rev;const data=await api.line(id);if(version!==rev||!data)return;
    line=data;line.render=data.geometry.map(path=>path.map(p=>xy(...p)));selectedStation=p;
    $("results").hidden=true;$("title").textContent=data.row[1];$("note").textContent=data.row[2]+" · "+(data.stops.length?`${data.stops.length} 个有来源的站所`:"已收录轨迹，暂无已核实的站所归属");
    const box=$("stopBox");box.hidden=!data.stops.length&&!data.connections.length;box.open=Boolean(p);
    $("stopTitle").textContent=data.order==="relation-order"?"沿线站序（OSM）":"线路关系所收录的站所（非时刻表顺序）";
    const el=$("stops");el.replaceChildren();data.stops.forEach((s,i)=>button((data.order==="relation-order"?`${i+1}. `:"")+s[1],()=>centreAt(s),el));
    for(const s of data.connections)button("接轨："+s[1],()=>centreAt(s),el);
    if(p)centreAt(p);else fit(data.row[4]);msg("");
    history.replaceState(null,"","#"+encodeURIComponent(id));
  }
  function search(){
    const q=$("q").value.trim(),out=$("results");out.replaceChildren();out.hidden=!q;if(!q||!catalog)return;
    const q2=catalog.aliases[q]||q;let n=0;
    const list=catalog.lines.filter(r=>r[1].includes(q2)).sort((a,b)=>Number(b[1]===q2)-Number(a[1]===q2));
    for(const r of list.slice(0,14)){button(r[1]+(r[0]!==r[1]?` (${r[4][0]}°N, ${r[4][1]}°E)`:"")+" · "+r[2],()=>show(r[0]),out);n++}
    const hits=pins.filter(s=>s[1].includes(q)).sort((a,b)=>Number(b[1]===q)-Number(a[1]===q));
    for(const s of hits.slice(0,12))for(const id of s[5].slice(0,5)){button(s[1]+"站 · "+(rowsByID.get(id)?.[1]||id),()=>show(id,s),out);n++}
    if(!n)out.textContent="未收录。";
  }
  function clickAt(a,b){const m=markers.find(([u,v])=>Math.hypot(a-u,b-v)<9);if(m){centreAt(m[2]);return}
    let hit,dist=7;for(const [p,q,id] of strokes){const dx=q[0]-p[0],dy=q[1]-p[1],t=Math.max(0,Math.min(1,((a-p[0])*dx+(b-p[1])*dy)/(dx*dx+dy*dy||1))),v=Math.hypot(a-p[0]-t*dx,b-p[1]-t*dy);if(v<dist){hit=id;dist=v}}
    if(hit){const [wx,wy]=world(a,b);api.resolve(hit,[Math.atan(Math.sinh(Math.PI*(1-2*wy)))*180/Math.PI,wx*360-180]).then(r=>r&&show(r[0]));}
  }
  const pts=new Map();let down,maxTravel=0,pinching=false;
  const pointer=e=>{let r=can.getBoundingClientRect();return [e.clientX-r.left,e.clientY-r.top]};
  const span=()=>{const [a,b]=[...pts.values()];return Math.hypot(a[0]-b[0],a[1]-b[1])};
  can.onpointerdown=e=>{can.setPointerCapture(e.pointerId);const p=pointer(e);pts.set(e.pointerId,p);if(pts.size===1){down=p;maxTravel=0;pinching=false}else pinching=true};
  can.onpointermove=e=>{const old=pts.get(e.pointerId);if(!old)return;const prev=pts.size===2?span():0,p=pointer(e);pts.set(e.pointerId,p);
    if(pts.size===2&&prev>0){const [a,b]=[...pts.values()];zoom(Math.log2(Math.max(1,span())/prev),[(a[0]+b[0])/2,(a[1]+b[1])/2]);}
    else{maxTravel=Math.max(maxTravel,Math.hypot(p[0]-down[0],p[1]-down[1]));x-=(p[0]-old[0])/scale();y-=(p[1]-old[1])/scale();queue()}};
  can.onpointerup=e=>{const p=pointer(e);pts.delete(e.pointerId);if(!pinching&&maxTravel<6)clickAt(...p)};can.onpointercancel=e=>pts.delete(e.pointerId);
  can.addEventListener("wheel",e=>{e.preventDefault();zoom(Math.max(-1,Math.min(1,-e.deltaY/180)),pointer(e))},{passive:false});
  can.onkeydown=e=>{if(e.key==="+"||e.key==="=")zoom(1);else if(e.key==="-")zoom(-1);else if(e.key.startsWith("Arrow")){e.preventDefault();x+=({"ArrowRight":1,"ArrowLeft":-1}[e.key]||0)*80/scale();y+=({"ArrowDown":1,"ArrowUp":-1}[e.key]||0)*80/scale();queue()}};
  $("plus").onclick=()=>zoom(1);$("minus").onclick=()=>zoom(-1);
  $("country").onclick=()=>{rev++;line=null;selectedStation=null;$("stopBox").hidden=true;$("title").textContent="全国简图";$("note").textContent="点线或搜索线路、车站";$("q").value="";search();fit([18,73,54,135]);history.replaceState(null,"",location.pathname)};
  $("q").oninput=search;$("q").onkeydown=e=>{if(e.key==="Enter")$("results").querySelector("button")?.click();if(e.key==="Escape")$("results").hidden=true};
  $("download").onclick=()=>{$("packs").showModal();updateProgress();loadExtras().catch(()=>{})};
  async function loadExtras(){
    const out=$("extraPacks");if(out.childElementCount)return;
    const root=api.base.hostname==="appassets.androidplatform.net"
      ? new URL("https://wongary.github.io/railway-atlas/") : new URL("../../",api.base);
    const m=await api.local("extras.json");
    for(const p of m.packages){const a=document.createElement("a");a.href=p.url||new URL(p.path,root);
      a.textContent=`${p.title} · ${(p.bytes/1e6).toFixed(1)} MB`;if(!p.url&&root.origin===location.origin)a.download=p.path.split("/").pop();
      else{a.target="_blank";a.rel="noopener"}out.append(a);}
  }
  function updateProgress(){if(!manifest)return;const k=$("region").value,items=Object.entries(manifest.cells).filter(([,e])=>k==="all"||e.region===k),have=items.filter(([key,e])=>installed.cells[key]===e.sha256).length;
    $("progress").textContent=`${(items.reduce((s,[,e])=>s+e.bytes,0)/1e6).toFixed(1)} MB · 已保存 ${have}/${items.length} 个网格`; }
  $("region").onchange=updateProgress;
  $("go").onclick=async()=>{const go=$("go");go.disabled=true;$("railSyncCheck").disabled=$("railSyncApply").disabled=true;try{
    $("progress").textContent="正在校验并下载…";await api.install($("region").value,(n,t)=>{$("progress").textContent=`已校验 ${(n/1e6).toFixed(1)} / ${(t/1e6).toFixed(1)} MB`});
    installed=await api.active(true);requestedKeys="";updateProgress();queue();
  }catch(e){$("progress").textContent=e.message+"。已安装的地区仍可用，再点下载可重试。"}finally{go.disabled=false;$("railSyncCheck").disabled=$("railSyncApply").disabled=false}};
  new ResizeObserver(()=>queue()).observe(can);
  if(api.base.hostname==="appassets.androidplatform.net"){
    const publicPage=new URL("https://wongary.github.io/railway-atlas/station-directory/rail-offline/");
    for(const a of document.querySelectorAll("#packs a[href]"))a.href=new URL(a.getAttribute("href"),publicPage);
  }
  (async()=>{[catalog,manifest,pins]=await Promise.all([api.catalog(),api.local("packs.json"),api.local("pins.json")]);
    rowsByID=new Map(catalog.lines.map(r=>[r[0],r]));const raw=await api.local("coarse.json");coarse=raw.map(([id,p])=>{const [s,w,n,e]=rowsByID.get(id)[4];return [id,[...xy(n,w),...xy(s,e)],linePaths(p)]});
    try{installed=await api.active()}catch(e){msg("细轨存储不可用："+e.message)}
    window.addEventListener("atlas-rail-updated",async()=>{
      const epoch=++detailEpoch;requestedKeys="";nearTiles=[];
      const next=await api.active(true);
      if(epoch!==detailEpoch)return;
      installed=next;updateProgress();queue();
    });
    api.bindSync();
    const select=$("region");select.add(new Option("全国", "all"));for(const [k,v] of Object.entries(manifest.regions))select.add(new Option(v,k));
    $("edition").textContent=`${catalog.lines.length} 条线路或分段`;$("note").textContent="点线或搜索线路、车站";W=can.clientWidth;H=can.clientHeight;
    fit([18,73,54,135]);const target=decodeURIComponent(location.hash.slice(1));if(target)await show(target);
  })().catch(e=>msg("基础资料未能读取："+e.message));
  if(isSecureContext&&!location.hostname.endsWith("androidplatform.net")&&location.protocol!=="atlasrail:"&&"serviceWorker" in navigator){
    $("baseStatus").textContent="正在保存线路目录和简图，首次打开请保持联网。";
    navigator.serviceWorker.register("sw.js",{updateViaCache:"none"}).then(()=>navigator.serviceWorker.ready)
      .then(()=>{$("baseStatus").textContent="线路目录和简图已保存，可断网查看。"})
      .catch(e=>{$("baseStatus").textContent="浏览器未保存基础包："+e.message});
  }
})();
