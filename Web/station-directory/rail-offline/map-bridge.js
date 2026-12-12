globalThis.CNRailMapBridge=(()=>{
  let indexWork;
  function stationIndex(){return indexWork??=RailOffline.local("pins.json").then(rows=>{
    const ix=new Map();for(const s of rows){if(!ix.has(s[1]))ix.set(s[1],[]);ix.get(s[1]).push(s)}return ix;
  }).catch(e=>{indexWork=null;throw e})}
  async function prime(positions,stations){
    for(const [name,ss] of await stationIndex())if(ss.length===1){
      const s=ss[0];if(!positions.has(name))positions.set(name,[s[2],s[3]]);stations.add(name);
    }
  }
  async function reverse(root,name,point){
    const ss=(await stationIndex()).get(name)||[];if(!root.isConnected||!ss.length)return;
    const rows=point?ss.filter(s=>Math.hypot((s[2]-point[0])*111195,(s[3]-point[1])*111195*Math.cos(s[2]*Math.PI/180))<350):ss;
    if(!rows.length)return;
    const sec=document.createElement("section");sec.dataset.offlineStation=name;
    const h=document.createElement("strong");h.textContent="所属铁路（离线包）";sec.append(h);
    const c=await RailOffline.catalog(),ix=new Map(c.lines.map(r=>[r[0],r[1]]));
    for(const s of rows)for(const id of s[5]){
      const b=document.createElement("button");b.type="button";b.textContent=(ix.get(id)||id)+(rows.length>1?` · ${s[2].toFixed(2)}°N`:"");
      b.dataset.lineId=id;b.onclick=()=>LineFocus.offline(id);sec.append(b);
    }if(root.isConnected)root.prepend(sec);
  }
  function showStops(data){
    const pane=document.getElementById("infoContent");if(!pane)return;
    pane.querySelector("[data-cnrail-sequence]")?.remove();
    const sec=document.createElement("section");sec.dataset.cnrailSequence=data.row[0];
    const head=document.createElement("strong");head.textContent=data.row[1]+` · ${data.stops.length} 个已收录站所`;sec.append(head);
    const note=document.createElement("p");note.textContent=data.order==="relation-order"?"沿线站序（OSM）":data.stops.length?"线路关系所列成员；未核实先后顺序。":"已收录实轨，暂无可核实的站表。";sec.append(note);
    const list=document.createElement(data.order==="relation-order"?"ol":"ul");
    for(const s of [...data.stops,...data.connections]){const li=document.createElement("li"),b=document.createElement("button");
      b.type="button";b.textContent=(data.connections.includes(s)?"接轨站：":"")+s[1];b.onclick=()=>openStation(s,data.row[0]);li.append(b);list.append(li);}
    sec.append(list);pane.prepend(sec);
  }
  function openStation(s,id){
    const link=new URL("index.html",RailOffline.base);link.hash=encodeURIComponent(id);
    const panel=document.getElementById("infoContent");
    if(typeof selectStation==="function")selectStation(s[1],{pan:false});
    const button=document.createElement("a");button.href=link;button.textContent=`${s[1]} · 在线路离线图查看`;panel?.prepend(button);
  }
  async function fill(selection,name,live,paint,fit){
    const p=selection.parts?.[0]?.[0],near=Array.isArray(p)?p:p&&[p.lat,p.lng],data=await RailOffline.line(name,near);
    if(!data||!live())return false;
    const stops=[...data.stops,...data.connections];
    selection.backing=data.geometry;selection.stops=stops.map(s=>[s[1],[s[2],s[3]],"node/"+s[0]]);
    selection.selectStop=(n,id)=>{const s=stops.find(s=>id==="node/"+s[0])||stops.find(s=>s[1]===n);if(s)openStation(s,data.row[0])};
    selection.note="离线全览 · "+(data.stops.length?`${data.stops.length} 个沿线站所`:"暂无已核实站所");
    selection.overview={state:"offline",stations:data.stops.length,source:"OSM"};
    showStops(data);paint();if(selection.fittedLine&&!selection.cameraReleased)fit();return true;
  }
  return {fill,prime,reverse};
})();
