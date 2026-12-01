/* Shared by the browser and native JavaScriptCore. Coordinates are [lat, lon]. */
const RailSectionRouter = (() => {
  function lineKey(name) {
    return name.replace(/(?:高速铁路|高速线|高铁|客运专线|客专线|客专)$/, "高速");
  }
  const metres=(a,b)=>111195*Math.hypot(a[0]-b[0],(a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));
  function lineFiles(plan, files) {
    const byKey = new Map();
    for (const title of Object.keys(files)) {
      const key=lineKey(title);
      byKey.set(key,byKey.has(key) ? null : title);
    }
    return Object.fromEntries([...new Set(plan.edges.map(e=>e.lineName))].flatMap(name=>{
      const title=Object.hasOwn(files,name) ? name : byKey.get(lineKey(name));
      return title ? [[name,{title,file:files[title]}]] : [];
    }));
  }
  function valid(plan, stations) {
    return Array.isArray(plan?.nodes) && plan.nodes.length>=2 && plan.nodes.length<=5000 &&
      Array.isArray(plan.edges) && plan.edges.length===plan.nodes.length-1 &&
      plan.edges.every(e=>typeof e?.lineName==="string" && e.lineName.length) &&
      plan.nodes.every((n,i)=>typeof n?.station==="string" && Number.isInteger(n.kilometre) &&
        n.kilometre>=0 && (!i || n.kilometre>=plan.nodes[i-1].kilometre)) &&
      Array.isArray(plan.stopIndices) && plan.stopIndices.length===stations.length &&
      plan.stopIndices[0]===0 && plan.stopIndices.at(-1)===plan.nodes.length-1 &&
      plan.stopIndices.every((v,i)=>Number.isInteger(v) && plan.nodes[v]?.station===stations[i] &&
        (!i || v>plan.stopIndices[i-1]));
  }
  function options(plan, titles, groups, decode) {
    const jumps=plan.nodes.map(()=>[]), positions=new Map();
    plan.nodes.forEach((n,i)=>{
      if (!positions.has(n.station)) positions.set(n.station,[]);
      positions.get(n.station).push(i);
    });
    const stops=new Set(plan.stopIndices);
    for (const [name,{title,file}] of Object.entries(titles)) {
      const line=groups[file]?.[title];
      if (!line) continue;
      for (const [a,b,encoded] of line.edges) for (const dir of [1,-1]) {
        const first=dir===1 ? a : b, count=b-a;
        for (const i of positions.get(line.nodes[first])||[]) {
          const j=i+count;
          if (j>=plan.nodes.length || count<=0) continue;
          let k=0;
          for (; k<=count; k++) {
            if (plan.nodes[i+k].station!==line.nodes[first+k*dir] ||
                (k<count && plan.edges[i+k].lineName!==name) ||
                (k>0 && k<count && stops.has(i+k))) break;
          }
          if (k<=count) continue;
          const points=decode(encoded);
          if (points.length<2) continue;
          if (dir<0) points.reverse();
          const length=points.slice(1).reduce((s,p,v)=>s+metres(points[v],p),0);
          const expected=(plan.nodes[j].kilometre-plan.nodes[i].kilometre)*1000;
          // Tariff marks can jump within one physical line. The stricter length
          // test applies between passenger stops AND at every line change below.
          if (expected<=0 || Math.abs(length-expected)>Math.max(2500,expected*.45)) continue;
          jumps[i].push({j,points,length});
        }
      }
    }
    return jumps;
  }
  // Keep alternatives which arrive on a different track in the same station.
  // A locally nearest platform need not have a continuous onward path.
  function connect(jumps, first, last, left, right) {
    const at=new Map([[first,[{end:left,cost:0}]]]);
    for (let i=first;i<last;i++) for (const state of at.get(i)||[]) {
      for (const edge of jumps[i]) {
        if (edge.j>last) continue;
        const gap=state.end ? metres(state.end,edge.points[0]) : 0;
        if (gap>120) continue;
        const end=edge.points.at(-1), cost=state.cost+gap;
        const states=at.get(edge.j)||[], same=states.findIndex(s=>s.end[0]===end[0] && s.end[1]===end[1]);
        if (same>=0 && states[same].cost<=cost) continue;
        const next={end,cost,parent:state,edge};
        if (same>=0) states[same]=next; else states.push(next);
        at.set(edge.j,states);
      }
    }
    let best,bestCost=Infinity;
    for (const state of at.get(last)||[]) {
      const gap=right ? metres(state.end,right) : 0;
      if (gap<=120 && gap+state.cost<bestCost) {best=state;bestCost=gap+state.cost;}
    }
    if (!best) return null;
    const pieces=[];
    while (best.edge) {pieces.push(best.edge);best=best.parent;}
    return pieces.reverse();
  }
  function complete(plan,stations,titles,groups,decode,existing=[]) {
    const legs=stations.slice(1).map((_,i)=>existing[i]||[]);
    if (!valid(plan,stations)) return legs;
    const jumps=options(plan,titles,groups,decode), stops=plan.stopIndices;
    function fill(a,b) {
      const pieces=connect(jumps,stops[a],stops[b],legs[a-1]?.at(-1),legs[b]?.[0]);
      if (!pieces) return false;
      let i=a, part=[], lineStart=stops[a], lineLength=0;
      const ready=[];
      for (const edge of pieces) {
        lineLength+=edge.length;
        if (edge.j===stops[i+1] || plan.edges[edge.j]?.lineName!==plan.edges[edge.j-1].lineName) {
          const fare=(plan.nodes[edge.j].kilometre-plan.nodes[lineStart].kilometre)*1000;
          if (Math.abs(lineLength-fare)>Math.max(2500,fare*.18)) return false;
          lineStart=edge.j; lineLength=0;
        }
        for (const p of edge.points) {
          const prev=part.at(-1);
          if (!prev || prev[0]!==p[0] || prev[1]!==p[1]) part.push(p);
        }
        if (edge.j===stops[i+1]) {
          const expected=(plan.nodes[stops[i+1]].kilometre-plan.nodes[stops[i]].kilometre)*1000;
          const length=part.slice(1).reduce((s,p,k)=>s+metres(part[k],p),0);
          if (Math.abs(length-expected)>Math.max(2500,expected*.18)) return false;
          ready.push(part); part=[]; i++;
        }
      }
      ready.forEach((points,k)=>{legs[a+k]=points;});
      return true;
    }
    for (let a=0;a<legs.length;) {
      if (legs[a].length>=2) { a++; continue; }
      let b=a+1;
      while (b<legs.length && legs[b].length<2) b++;
      if (!fill(a,b) && b>a+1) for (let i=a;i<b;i++) fill(i,i+1);
      a=b;
    }
    return legs;
  }
  return {valid,lineFiles,complete};
})();
