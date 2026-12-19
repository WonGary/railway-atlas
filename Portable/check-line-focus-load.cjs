// 本机 Edge / Chromium，通过真实车站面板展开线路，并等到 Leaflet 画完。
const assert=require("node:assert/strict");
const fs=require("node:fs"), path=require("node:path"), {execFileSync}=require("node:child_process");
const {withBrowser}=require("./check-history-network.cjs");
const root=path.resolve(__dirname,".."), web=path.join(root,"Web");
const index=JSON.parse(fs.readFileSync(path.join(web,"station-directory/overviews/index.json")));
const dormant=process.platform==="darwin" ? new Set(execFileSync("find",["Web","-type","f","-flags","+dataless"],{cwd:root,encoding:"utf8"}).trim().split("\n")) : new Set();
const mime={".js":"text/javascript",".mjs":"text/javascript",".json":"application/json",".css":"text/css",".wasm":"application/wasm",".html":"text/html"};
const delay=ms=>new Promise(r=>setTimeout(r,ms));
withBrowser(async({browser,url})=>{
  async function openCase(width=1440) {
    const context=await browser.newContext({viewport:{width,height:900},serviceWorkers:"block",locale:"zh-CN"});
    const page=await context.newPage(), requests=[], errors=[];
    const controls={};
    page.on("pageerror",e=>errors.push(e.message));
    await context.route("**/*",async route=>{
      const u=new URL(route.request().url());
      if(u.origin!==new URL(url).origin) return route.abort();
      if(u.pathname.includes("/overviews/") && !u.pathname.endsWith("index.json")) {
        requests.push(u.pathname);
        if (controls.interceptor && await controls.interceptor(route,u.pathname)) return;
      }
      const f="Web"+decodeURIComponent(u.pathname);
      if(dormant.has(f)) { // Don't hydrate iCloud to run this check: use the local Git object.
        const body=execFileSync("git",["cat-file","blob",":"+f],{cwd:root,maxBuffer:32*1024*1024});
        return route.fulfill({body,contentType:mime[path.extname(f)]||"application/octet-stream"});
      }
      return route.continue();
    });
    await page.goto(url,{waitUntil:"domcontentloaded"});
    await page.waitForFunction(()=>typeof state!=="undefined" && state.map && state.corridor && !document.querySelector("#homeMap").disabled);
    return {page,context,requests,controls,errors};
  }
  async function board(page,station) {
    await page.evaluate(station=>{setWorkspaceOpen(false);showStationBoard(station);},station);
    const el=page.locator("#infoContent [data-directory-group=lines]");
    await el.locator(":scope > summary").evaluate(s=>{if (!s.parentNode.open) s.click();});
    return el;
  }
  async function select(body,title) {
    const summary=body.locator("summary").filter({hasText:new RegExp("^"+title+" ·")});
    return summary.evaluate(s=>{const t=performance.now();s.click();return t;});
  }
  async function painted(page,start,title,n) {
    try {
      await page.waitForFunction(({title,n})=>{
        const s=LineFocus.active, pane=state.map.getPane("lineFocus");
        if (s?.title!==title || s.overview?.state!=="complete" || pane.querySelectorAll("path.leaflet-interactive").length<n) return false;
        const expected=s.directory?s.parts:s.backing, drawn=new Set();
        const key=(n,lat1,lon1,lat2,lon2)=>[n,lat1,lon1,lat2,lon2].join("/");
        state.map.eachLayer(l=>{
          if (!(l instanceof L.Polyline) || l.options.pane!=="lineFocus" || l.options.weight!==4.4 || !l.getElement()?.isConnected) return;
          for(const part of l.getLatLngs()) if(part.length>=2) drawn.add(key(part.length,part[0].lat,part[0].lng,part.at(-1).lat,part.at(-1).lng));
        });
        return expected?.length>0 && expected.every(p=>drawn.has(key(p.length,...p[0],...p.at(-1))));
      },{title,n},{polling:"raf",timeout:10000});
    } catch(e) {
      console.error(await page.evaluate(()=>({title:LineFocus.active?.title,overview:LineFocus.active?.overview,
        note:document.querySelector("#lineFocusNote").textContent,markers:state.map.getPane("lineFocus").querySelectorAll("path.leaflet-interactive").length})));
      throw e;
    }
    return page.evaluate(async start=>{
      await new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done)));
      const s=LineFocus.active;
      return {ms:Math.round(performance.now()-start),...s.overview,paths:s.parts.length,
        endpoints:[s.stops[0][0],s.stops.at(-1)[0]],note:document.getElementById("lineFocusNote").textContent};
    },start);
  }
  if(process.argv.includes("--guide")) {
    for(const [width,theme] of [[390,"dark"],[1440,"light"]]) {
      const {page,context}=await openCase(width);
      try {
        await page.emulateMedia({colorScheme:theme});
        await page.evaluate(()=>setWorkspaceOpen(true));
        await page.locator('button[data-view="settings"]').click();
        await page.locator('a[href="./guide/index.html#lines"]').click();
        assert.equal(new URL(page.url()).hash,"#lines");
        const info=await page.evaluate(()=>({
          heading:document.querySelector("#lines h2")?.textContent,
          overflow:document.documentElement.scrollWidth>innerWidth,
          broken:[...document.querySelectorAll('a[href^="#"]')].filter(a=>!document.getElementById(a.hash.slice(1))).length
        }));
        assert.equal(info.heading,"查看一条线的全部站所");assert.equal(info.overflow,false);assert.equal(info.broken,0);
        await page.getByRole("link",{name:"返回地图",exact:true}).click();
        await page.waitForSelector("#mapTopbar");console.log(`guide ${width}px ${theme}: 设置 → 查看全线 → 返回地图`);
      } finally {await context.close();}
    }
    return;
  }
  if(process.argv.includes("--station-live")) {
    const receipts=[];
    for(const [title,station,indices] of [["青盐线","青岛北",[1,3,6,11]],["丰沙线","北京丰台",[1]],["昆河线","王家营",[]]]) {
      const {page,context}=await openCase(),filename=index.files[title];
      const pack=JSON.parse(fs.readFileSync(path.join(web,"station-directory/overviews",filename))),row=pack[title];
      const oracle=indices.map(i=>[i,row.names[i],row.pins[i]]);
      try {
        if(indices.length) {
          for(const i of indices){row.pins[i]=null;delete row.stationSources[i];}
          row.lookupMissing=indices;
          await page.route("**/overviews/"+filename,r=>r.fulfill({json:pack}));
        }
        const statuses=[];let sent=0;
        page.on("response",r=>{if(r.url().startsWith("https://qlever.dev/api/osm-planet?")) statuses.push(r.status());});
        await page.route("https://qlever.dev/api/osm-planet?**",r=>{sent++;return r.continue();});
        const body=await board(page,station),start=await select(body,title);
        await page.waitForFunction(t=>LineFocus.active?.title===t,title);
        await page.evaluate(()=>LineFocus.active.work);
        const result=await page.evaluate(async({start,oracle})=>{
          await new Promise(ok=>requestAnimationFrame(()=>requestAnimationFrame(ok)));
          const markers=[];state.map.eachLayer(l=>{if(l.options?.atlasFocusName&&l.getElement()?.isConnected)markers.push(l);});
          return {ms:Math.round(performance.now()-start),restored:oracle.filter(([i,n,p])=>
            LineFocus.active.onlineSources?.[i] && markers.some(l=>l.options.atlasFocusName===n&&l.getLatLng().distanceTo(p)<3)
          ).map(([,n])=>n),overview:LineFocus.active.overview};
        },{start,oracle});
        const value={case:indices.length?"public-source-withheld-control":"public-source-real-holes",title,indices,queries:sent,statuses,...result};
        console.log(JSON.stringify(value));receipts.push(value);
        // Keep the per-selection receipt even if an upstream source is slow or down.
      } finally {await context.close();}
    }
    if(process.env.RAILWAY_STATION_LIVE) fs.writeFileSync(process.env.RAILWAY_STATION_LIVE,JSON.stringify(receipts,null,2)+"\n");
    for(const r of receipts) {
      assert.deepEqual(r.statuses,[200],r.title);assert.equal(r.queries,1,r.title);
      if(r.indices.length) {
        assert.equal(r.restored.length,r.indices.length,r.title);
        assert.ok(r.ms<5000,`${r.title} 公网取回站位并上图：${r.ms} ms`);
      } else {
        assert.equal(r.overview.state,"partial");assert.ok(r.overview.stations<r.overview.totalStations);
        assert.deepEqual(r.overview.missingStations,["广卫村","跑马山"]);
      }
    }
    return;
  }
  if(process.argv.includes("--station-lookup")) {
    const title="青盐线",slot=6,name="合村所",ref="node/9246201063";
    const filename=index.files[title],pack=JSON.parse(fs.readFileSync(path.join(web,"station-directory/overviews",filename)));
    const row=pack[title],p=row.pins[slot];assert.equal(row.names[slot],name);
    assert.equal(row.stationSources[slot][0],ref);row.pins[slot]=null;delete row.stationSources[slot];row.lookupMissing=[slot];
    function tsv(points) {return "?id\t?n\t?p\n"+points.map(([lat,lon],i)=>
      `<https://www.openstreetmap.org/node/${9246201063+i}>\t"合村线路所"\tPOINT(${lon} ${lat})`).join("\n")+"\n";}
    for(const mode of ["late","switch","offline","ambiguous","wrong-region","failed-retry","held-remote","held-local","held-id"]) {
      const {page,context,errors}=await openCase();let release,touch,queries=0;
      const held=new Promise(r=>release=r),started=new Promise(r=>touch=r);
      try {
        const trial=structuredClone(pack);
        if(mode.startsWith("held-")) trial[title].lookupHeld={[slot]:[{
          ref:mode==="held-id"?ref:"node/1",p:mode==="held-local"?p:[39.9,116.4]
        }]};
        await page.route("**/overviews/"+filename,r=>r.fulfill({json:trial}));
        await page.route("https://qlever.dev/api/osm-planet?**",async r=>{
          queries++;touch();
          assert.ok(new URL(r.request().url()).searchParams.get("query").includes('"合村线路所"'));
          if(mode==="failed-retry" && queries===1) return r.fulfill({status:503,body:"temporarily unavailable"});
          if(mode==="late"||mode==="switch") await held;
          const points=mode==="ambiguous"?[p,[p[0]+.007,p[1]]]:mode==="wrong-region"?[[39.9,116.4]]:[p];
          try {await r.fulfill({contentType:"text/tab-separated-values",body:tsv(points)});} catch { /* old selection */ }
        });
        if(mode==="offline") await page.evaluate(()=>{AtlasPrefs.value.mode="cached";});
        const body=await board(page,"青岛北"),start=await select(body,title);
        if(mode!=="offline") await Promise.race([started,delay(4800).then(()=>{throw Error("站所查询没有启动");})]);
        if(mode==="late"||mode==="switch") {
          await page.waitForFunction(()=>LineFocus.active.overview?.stations===18);
          if(mode==="late") {
            await page.waitForFunction(()=>document.querySelector("#lineFocusNote").textContent.includes("仍在后台"),null,{timeout:7500});
            const initial=await page.evaluate(()=>LineFocus.active.stops.length);
            assert.equal(initial,18);release();
          } else {
            const other=await board(page,"北京南");await select(other,"京沪高速线");
            release();await page.waitForTimeout(150);
            assert.equal(await page.evaluate(()=>LineFocus.active.title),"京沪高速线");continue;
          }
        }
        if(mode==="failed-retry") {
          await page.waitForFunction(()=>LineFocus.active.overview?.retryable===true);
          await page.evaluate(()=>{const s=LineFocus.active;void LineFocus.directory(s.title,s.stops,s.requested,true,s.serviceDay);});
        }
        await page.evaluate(()=>LineFocus.active.work);
        const info=await page.evaluate(async({start,name,p})=>{
          await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
          let pin=false;
          state.map.eachLayer(l=>{if(l.options?.atlasFocusName===name && l.getElement()?.isConnected && l.getLatLng().distanceTo(p)<2) pin=true;});
          return {ms:Math.round(performance.now()-start),pin,state:LineFocus.active.overview.stations};
        },{start,name,p});
        const restored=mode==="late"||mode==="failed-retry"||mode==="held-remote";
        assert.equal(info.pin,restored);assert.equal(info.state,restored?19:18);
        if(mode==="late") assert.ok(info.ms>5000);
        assert.equal(queries,mode==="offline"?0:mode==="failed-retry"?2:1);
        console.log(JSON.stringify({case:"online-station-"+mode,...info,queries}));assert.deepEqual(errors,[]);
      } finally {release();await context.close();}
    }
    return;
  }
  if(process.argv.includes("--station-gaps")||process.argv.includes("--station-cold")) {
    const input=path.join(root,"Scripts/line-overview-inputs");
    const baseline=JSON.parse(fs.readFileSync(path.join(input,"station-gaps-20261124.json"))).lines;
    const matches=JSON.parse(fs.readFileSync(path.join(input,"station-matches.json"))).lines;
    const source=title=>JSON.parse(fs.readFileSync(path.join(web,"station-directory/overviews",index.files[title])))[title];
    async function markers(page,title,start) {
      const verified=matches[title]?.items || {}, missing=baseline[title].missing.filter(([i])=>!verified[i]).map(pair=>pair[1]);
      const pack=source(title), wanted=Object.values(verified), expected=pack.pins.filter(Boolean).length;
      await page.waitForFunction(({title,wanted,missing,expected})=>{
        const s=LineFocus.active;
        if(s?.title!==title||s.overview?.stations!==expected) return false;
        const markers=[];
        state.map.eachLayer(l=>{
          if(l instanceof L.CircleMarker && l.options.pane==="lineFocus" && l.getElement()?.isConnected) markers.push(l);
        });
        return wanted.every(({name,p})=>markers.some(l=>l.options.atlasFocusName===name && l.getLatLng().distanceTo(p)<2))
          && missing.every(n=>!markers.some(l=>l.options.atlasFocusName===n));
      },{title,wanted,missing,expected},{polling:"raf",timeout:10000});
      return page.evaluate(async t=>{
        await new Promise(ok=>requestAnimationFrame(()=>requestAnimationFrame(ok)));
        return Math.round(performance.now()-t);
      },start);
    }
    const coldOnly=process.argv.includes("--station-cold"),coldPanels=[];
    for(let run=0;run<(coldOnly?5:1);run++) for(const [title,station,width] of [["青盐线","青岛北",390],["京沪高速线","北京南",1440],
      ["丰沙线","北京丰台",390],["川青线青黄段","什邡西",1440]]) {
      const {page,context,errors}=await openCase(width);
      try {
        const body=await board(page,station),t=await select(body,title),ms=await markers(page,title,t);
        assert.deepEqual(errors,[]);
        const receipt={case:"station-gaps-cold-panel",run:run+1,title,width,ms,recovered:Object.keys(matches[title].items).length};
        coldPanels.push(receipt);console.log(JSON.stringify(receipt));
      } finally {await context.close();}
    }
    if(coldOnly) {
      const sorted=coldPanels.map(x=>x.ms).sort((a,b)=>a-b);
      const summary={selections:sorted.length,p50:sorted[Math.ceil(sorted.length*.5)-1],p95:sorted[Math.ceil(sorted.length*.95)-1],
        slowest:sorted.at(-1),over:sorted.filter(v=>v>=5000).length};
      if(process.env.RAILWAY_STATION_COLD) fs.writeFileSync(process.env.RAILWAY_STATION_COLD,JSON.stringify({summary,coldPanels},null,2)+"\n");
      console.log(JSON.stringify(summary));assert.equal(summary.over,0);return;
    }
    assert.ok(coldPanels.every(p=>p.ms<5000));
    const {page,context,errors}=await openCase();
    try {
      // Same-origin assets on loopback, no external service; start every line with no initial markers.
      await page.evaluate(()=>{AtlasPrefs.value.mode="cached";setWorkspaceOpen(false);});
      const times=[];let recovered=0,zero=0;
      for(const title of Object.keys(baseline).sort()) {
        const names=source(title).names;
        const start=await page.evaluate(({title,names})=>{
          LineFocus.clear();const t=performance.now();void LineFocus.directory(title,[],names,true);return t;
        },{title,names});
        const ms=await markers(page,title,start);
        const n=Object.keys(matches[title]?.items||{}).length;
        if(n){times.push({title,ms});recovered+=n;}else zero++;
      }
      times.sort((a,b)=>a.ms-b.ms);
      const over=times.filter(s=>s.ms>=5000);
      const summary={case:"original-station-gaps",inspected:Object.keys(baseline).length,improved:times.length,
        recovered,zero,over,p50:times[Math.ceil(.5*times.length)-1],p95:times[Math.ceil(.95*times.length)-1],slowest:times.at(-1)};
      console.log(JSON.stringify(summary));
      if(process.env.RAILWAY_STATION_BENCH) fs.writeFileSync(process.env.RAILWAY_STATION_BENCH,JSON.stringify({summary,coldPanels,times},null,2)+"\n");
      assert.deepEqual(over,[]);assert.deepEqual(errors,[]);
    } finally {await context.close();}
    return;
  }
  if (process.argv.includes("--catalog")) {
    // Check the same source edition as the data test. Only pass names into the
    // application: station coordinates and paths must come from its own reader.
    const {page,context,errors}=await openCase(), results=[];
    const candidates=[];
    for (const file of new Set(Object.values(index.files))) {
      const pack=JSON.parse(fs.readFileSync(path.join(web,"station-directory/overviews",file)));
      for (const [title,r] of Object.entries(pack)) {
        const spans=new Set();
        for (const [a,b] of r.edges) for (let i=a;i<b;i++) spans.add(i);
        if(r.names.length>=2 && r.pins.every(Boolean) && spans.size===r.names.length-1 && !r.gaps.length) candidates.push([title,r.names]);
      }
    }
    try {
      assert.ok(candidates.length);
      await page.evaluate(()=>setWorkspaceOpen(false));
      for (const [title,names] of candidates.sort(([a],[b])=>a<b?-1:a>b?1:0)) {
        const start=await page.evaluate(({title,names})=>{
          LineFocus.clear();const t=performance.now();void LineFocus.directory(title,[],names,true);return t;
        },{title,names});
        const r=await painted(page,start,title,names.length);
        assert.equal(r.stations,names.length,title);assert.equal(r.sections,names.length-1,title);assert.equal(r.joinGaps,0,title);
        assert.deepEqual(r.endpoints,[names[0],names.at(-1)],title);
        results.push({title,ms:r.ms});if(r.ms>=5000) console.error("over budget",title,r.ms);
      }
      results.sort((a,b)=>a.ms-b.ms);
      const over=results.filter(x=>x.ms>=5000);
      console.log(JSON.stringify({case:"catalog-local",edition:index.edition,measured:results.length,overBudget:over.length,
        p50ms:results[Math.ceil(results.length*.5)-1].ms,p95ms:results[Math.ceil(results.length*.95)-1].ms,slowest:results.at(-1)}));
      assert.equal(over.length,0);assert.deepEqual(errors,[]);
    } finally {await context.close();}
    return;
  }
  for (const [station,title,n,first,last,width] of [
    ["富裕","富西线",56,"富裕","古莲",1440],["郑州","陇海线",83,"连云港东","兰州",390]
  ]) {
    const {context,page,requests,errors}=await openCase(width);
    try {
      const body=await board(page,station);
      for (let i=0;i<6;i++) {
        if(i===1) await context.setOffline(true);
        const start=await select(body,title);
        const result=await painted(page,start,title,n);
        assert.equal(result.stations,n);assert.equal(result.sections,n-1);assert.equal(result.joinGaps,0);
        assert.deepEqual(result.endpoints,[first,last]);assert.ok(result.ms<5000,JSON.stringify(result));
        console.log(JSON.stringify({case:i?"offline-hot":"cold",title,width,...result}));
        await select(body,title);await page.waitForFunction(()=>!LineFocus.active);
      }
      assert.equal(requests.filter(p=>p.endsWith("/"+index.files[title])).length,1);
      assert.deepEqual(errors,[]);
    } finally {await context.close();}
  }
  for (const action of ["late","switch","clear"]) {
    const {page,context,controls,errors}=await openCase();
    let release,started;
    const hold=new Promise(r=>release=r), touched=new Promise(r=>started=r);
    controls.interceptor=async (route,p)=>{
      if(!p.endsWith("/"+index.files["富西线"])) return false;
      started(); await hold;
      try {await route.fulfill({contentType:"application/json",body:fs.readFileSync(path.join(web,p))});} catch { /* cancelled request */ }
      return true;
    };
    try {
      const body=await board(page,"富裕");
      const start=await select(body,"富西线");await touched;
      if(action==="late") {
        await page.waitForFunction(()=>document.querySelector("#lineFocusNote").textContent.includes("仍在后台"),null,{timeout:7500});
        const same=await page.evaluate(()=>{const s=LineFocus.active;void LineFocus.directory(s.title,s.stops,s.requested,true,s.serviceDay);return s===LineFocus.active;});
        assert.ok(same);
        const before=await page.evaluate(()=>{state.map.setView([49,125],8,{animate:false}); return state.map.getCenter();});
        await delay(550);release();
        const result=await painted(page,start,"富西线",56);
        assert.ok(result.ms>5000);assert.equal(result.sections,55);
        assert.deepEqual(await page.evaluate(()=>{const c=state.map.getCenter();return {lat:c.lat,lng:c.lng};}),{lat:before.lat,lng:before.lng});
        console.log(JSON.stringify({case:action,...result}));
      } else {
        if(action==="switch") {
          const other=await board(page,"郑州"), start2=await select(other,"陇海线");
          await painted(page,start2,"陇海线",83);
        } else await page.locator("#clearLineFocus").evaluate(b=>b.click());
        release();await delay(100);
        assert.equal(await page.evaluate(()=>LineFocus.active?.title??null),action==="clear"?null:"陇海线");
        console.log(action+" PASS");
      }
      assert.deepEqual(errors,[]);
    } finally {release();await context.close();}
  }
  {
    const {page,context,errors}=await openCase();
    try {
      const start=await page.evaluate(()=>{
        const t=performance.now(),name="富嫩线";
        RailMapLayers.inspect(name,{railway:"rail",name},false,null,{match:{name},parts:[]});
        return t;
      });
      const result=await painted(page,start,"富嫩线",56);
      assert.equal(result.sections,55);
      assert.ok(await page.evaluate(()=>!LineFocus.active.directory && LineFocus.active.backing.length>=55));
      console.log("physical alias PASS");assert.deepEqual(errors,[]);
    } finally {await context.close();}
  }
  // A named section and an independently dated shape can finish without a stalled
  // section index. Also keep the first section visible when the shape itself is late.
  for (const slowTrain of [false,true]) {
    const {page,context,errors}=await openCase();
    let release,requested,releaseIndex,requestedIndex;
    const hold=new Promise(r=>release=r), touched=new Promise(r=>requested=r);
    const slowIndex=new Promise(r=>releaseIndex=r), indexStarted=new Promise(r=>requestedIndex=r);
    const title="验收支线", names=["验收甲","验收乙","验收丙"], pins=[[35,110],[35,110.11],[35,110.22]];
    function encoded(points) {
      let x=0,y=0,out="";
      for (const [lat,lon] of points) {
        const a=Math.round(lon*1e5),b=Math.round(lat*1e5);
        for (const d of [a-x,b-y]) {
          let v=(d<<1)^(d>>31);
          while(v>=32) {out+=String.fromCharCode(95+(v&31));v>>>=5;}
          out+=String.fromCharCode(63+v);
        }
        x=a;y=b;
      }
      return out;
    }
    const answer=(route,data)=>route.fulfill({json:data});
    try {
      await page.route("**/station-directory/lines/index.json",r=>answer(r,{[title]:"qa-first.json"}));
      await page.route("**/station-directory/lines/qa-first.json",r=>answer(r,{[title]:[[names[0],names[1],encoded(pins.slice(0,2))]]}));
      await page.route("**/station-directory/sections/index.json",async r=>{
        requestedIndex();await slowIndex;try {await answer(r,{files:{}});} catch { /* selection ended */ }
      });
      await page.route("**/station-directory/paths/qa-late.json",async r=>{
        requested();await hold;await answer(r,{paths:[encoded(pins.slice(1))],trains:{Q100:[{id:"qa",c:0,s:[[1],[2]],p:[0]}]}});
      });
      const start=await page.evaluate(({title,names,pins})=>{
        const date="2026-11-24", stops=names.map((n,i)=>[n,i*10]);
        globalThis.atlasRailDirectory={lines:[[title,stops]],names,coordinates:pins,edition:date,calendars:[["20261124"]],trains:[["Q100",0,[[1],[2]],"qa"]]};
        globalThis.atlasPathManifest={edition:date,groups:{Q1:"qa-late.json"},aliases:{}};
        const t=performance.now();LineFocus.directory(title,names.map((n,i)=>[n,pins[i]]),names,true)
          .then(()=>{globalThis.qaLineSettled=true;});return t;
      },{title,names,pins});
      await indexStarted;
      // The complete named A–B section must reach the map without the other index.
      await page.waitForFunction(()=>LineFocus.active.overview?.sections===1 && LineFocus.active.parts.length===1,
        null,{polling:"raf",timeout:4500});
      assert.ok(await page.evaluate(start=>performance.now()-start<5000,start));
      // A dated shape for B–C can start before that slow index comes back, too.
      await Promise.race([touched,delay(4500).then(()=>{throw Error("车次补查被另一个来源阻塞");})]);
      if (slowTrain) await page.waitForFunction(()=>LineFocus.active.overview?.sections===1 && document.querySelector("#lineFocusNote").textContent.includes("仍在后台"),null,{timeout:8000});
      assert.equal(await page.evaluate(()=>LineFocus.active.parts.length),1);
      release();
      const result=await painted(page,start,title,3);
      assert.equal(result.sections,2);assert.ok(slowTrain ? result.ms>5000 : result.ms<5000);
      await page.waitForFunction(()=>globalThis.qaLineSettled,null,{timeout:1000});
      console.log(JSON.stringify({case:slowTrain?"late-second-source":"fast-alternative",...result}));
      releaseIndex();
      if (!slowTrain) {assert.deepEqual(errors,[]);continue;}
      const partial=await page.evaluate(async({names,pins})=>{
        const s=[...names,"验收丁"];
        await LineFocus.directory("不存在的径路",names.map((n,i)=>[n,pins[i]]),s);
        return {overview:LineFocus.active.overview,parts:LineFocus.active.parts.length};
      },{names,pins});
      assert.equal(partial.overview.state,"partial");assert.equal(partial.parts,0);assert.equal(partial.overview.totalStations,4);
      console.log("missing source: partial, no invented line");assert.deepEqual(errors,[]);
    } finally {releaseIndex();release();await context.close();}
  }
}).catch(e=>{console.error(e);process.exitCode=1;});
