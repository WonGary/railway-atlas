// Check only public, edition-listed gaps. Never send an itinerary, map centre or GPS coordinate.
const LineStationLookup=(()=>{
  let template;
  const cache=new Map(), batchSize=8;
  const metres=(a,b)=>111195*Math.hypot(a[0]-b[0],(a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));
  function variants(n) {
    return [n,n+"站",...(n.endsWith("所") ? (n.endsWith("线路所")?[]:[n.slice(0,-1)+"线路所"]) : [n+"线路所",n+"乘降所",n+"乘降点",n+"信号所"])];
  }
  function acceptable(p,i,slots,line) {
    let sides=0,nearest=Infinity;
    for (const dir of [-1,1]) {
      let j=i+dir;
      while(j>=0 && j<slots.length && !slots[j]) j+=dir;
      if(j<0 || j>=slots.length) continue;
      const sub=line.slice(Math.min(i,j),Math.max(i,j)+1).map(s=>s[1]);
      if(sub.some((n,k)=>!Number.isFinite(n) || (k>0 && n<sub[k-1]))) continue;
      const km=sub.at(-1)-sub[0];if(km<=0 || km>90) continue;
      const d=metres(p,slots[j]);if(d<Math.max(0,km*320-1800) || d>km*1100+1700) return false;
      sides++;nearest=Math.min(nearest,km);
    }
    return (sides===2 && nearest<=45) || (sides>0 && line[i][0].endsWith("所") && nearest<=18);
  }
  async function lookup(names,signal) {
    const todo=names.filter(n=>!cache.has(n)||cache.get(n).until<Date.now());
    if(todo.length) {
      if(!template) {
        const r=await fetch("./station-directory/station-query.rq",{signal});
        if(!r.ok) throw Error("站所查询模板未载入");
        const text=await r.text();if(!text.includes("__NAMES__")) throw Error("无效站所查询模板");
        template=text;
      }
      const forms=new Map();
      for(const n of todo) for(const f of variants(n)) {if(!forms.has(f)) forms.set(f,[]);forms.get(f).push(n);}
      const u=new URL("https://qlever.dev/api/osm-planet");
      u.searchParams.set("query",template.replace("__NAMES__",()=>[...forms.keys()].map(n=>JSON.stringify(n)).join(" ")));
      u.searchParams.set("action","tsv_export");
      const request=new AbortController(),cancel=()=>request.abort();
      if(signal.aborted) throw Error("已换线");
      signal.addEventListener("abort",cancel,{once:true});
      const timer=setTimeout(cancel,25000);let text;
      try {
        const r=await fetch(u,{signal:request.signal,credentials:"omit",referrerPolicy:"no-referrer"});
        if(!r.ok) throw Error(`站所查询 HTTP ${r.status}`);
        const reader=r.body.getReader(),decoder=new TextDecoder();let size=0;text="";
        while(true) {
          const {done,value}=await reader.read();if(done) break;
          size+=value.byteLength;if(size>=131072){cancel();throw Error("站所查询回复过大");}
          text+=decoder.decode(value,{stream:true});
        }
        text+=decoder.decode();
      } finally {clearTimeout(timer);signal.removeEventListener("abort",cancel);}
      const [header,...rows]=text.trimEnd().split(/\r?\n/);
      if(header!=="?id\t?n\t?p") throw Error("站所查询格式已变");
      const found=new Map(todo.map(n=>[n,[]]));
      for(const row of rows) {
        const [id,label,wkt]=row.split("\t"), m=/^POINT\(([-.\d]+) ([-.\d]+)\)$/.exec(wkt);
        if(!/^<https:\/\/www\.openstreetmap\.org\/node\/\d+>$/.test(id)||!m) continue;
        const p=[Number(m[2]),Number(m[1])];if(!(17<p[0]&&p[0]<55&&72<p[1]&&p[1]<137)) continue;
        for(const n of forms.get(JSON.parse(label))||[]) found.get(n).push({p,id:id.slice(1,-1).split("/").at(-1)});
      }
      if(signal.aborted) return new Map();
      for(const [n,items] of found) {
        if(cache.size>=192) cache.delete(cache.keys().next().value);
        cache.set(n,{items,until:Date.now()+600000});
      }
    }
    return new Map(names.map(n=>[n,cache.get(n)?.items||[]]));
  }
  function nearTrace(point,paths) {
    if(!paths?.length) return true;
    const scale=Math.cos(point[0]*Math.PI/180);
    return paths.some(path=>path.some((b,i)=>{
      if(!i) return false;
      const a=path[i-1],x=(a[1]-point[1])*scale,y=a[0]-point[0],dx=(b[1]-a[1])*scale,dy=b[0]-a[0];
      const t=Math.min(1,Math.max(0,-(x*dx+y*dy)/(dx*dx+dy*dy||1)));
      return 111195*Math.hypot(x+t*dx,y+t*dy)<=1400;
    }));
  }
  async function resolve(indices,slots,line,signal,publish,through,heldByIndex) {
    for(let start=0;start<indices.length;start+=batchSize) {
      const batch=indices.slice(start,start+batchSize).filter(i=>!slots[i] && line[i]);
      const results=await lookup([...new Set(batch.map(i=>line[i][0]))],signal);
      if(signal.aborted) return;
      const additions=[];
      for(const i of batch) {
        const held=heldByIndex?.[i]||[], fits=p=>acceptable(p,i,slots,line)&&nearTrace(p,through?.get(i));
        // An unresolved *local* rival cannot be outvoted by a new name hit.
        // A namesake in another province must not suppress a newly surveyed site.
        if(held.some(h=>fits(h.p))) continue;
        const hits=(results.get(line[i][0])||[]).filter(v=>fits(v.p) &&
          !held.some(h=>h.ref==="node/"+v.id||metres(h.p,v.p)<=500));
        if(!hits.length || hits.some(v=>metres(v.p,hits[0].p)>500)) continue;
        additions.push({i,p:hits[0].p,ref:"node/"+hits[0].id});
      }
      for(const {i,p} of additions) slots[i]=p;
      if(additions.length) publish(additions);
    }
  }
  return {resolve};
})();
