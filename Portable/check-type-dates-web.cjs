// Pass a folder containing pinned source JSONs. All passenger fields here are fictional.
const {withBrowser}=require("./check-history-network.cjs"), assert=require("node:assert/strict");
const fs=require("node:fs"),path=require("node:path"),zlib=require("node:zlib");
const typeOnly=process.argv.includes("--type-only");
const src=process.env.ATLAS_SNAPSHOT_FIXTURES, output=process.env.ATLAS_CARD_QA;
if(!src && !typeOnly)throw Error("Set ATLAS_SNAPSHOT_FIXTURES to the verified inputs folder.");
withBrowser(async({browser,url})=>{
  const context=await browser.newContext({serviceWorkers:"block",viewport:{width:1300,height:960}}),page=await context.newPage();
  const crashes=[];page.on("pageerror",e=>crashes.push(e.message));
  const id=x=>page.locator("#"+x);
  try{
    if(!typeOnly && !process.env.ATLAS_LIVE_CALENDAR)await page.route("https://raw.githubusercontent.com/gpx0214/gpx0214.github.io/**/js/*.csv*",route=>{
      const name=path.basename(new URL(route.request().url()).pathname);
      return route.fulfill({body:zlib.gunzipSync(fs.readFileSync(path.join(src,"calendar-inputs",name+".gz"))),
        headers:{"access-control-allow-origin":"*","content-type":"text/csv; charset=utf-8"}});
    });
    const fontURL=new URL("fonts/RailSpecimenTrain-Regular.ttf",url);
    const trainResponse=page.waitForResponse(res=>new URL(res.url()).pathname===fontURL.pathname && res.ok());
    await page.goto(url.split("#")[0]+"#datedTimetable",{waitUntil:"domcontentloaded"});
    await id("datedTimetableNumber").waitFor({state:"visible"});
    assert.ok(await id("datedTimetable").evaluate(el=>el.open));
    assert.match(await id("datedTimetableDay").inputValue(),/^\d{4}-\d{2}-\d{2}$/);
    await page.evaluate(()=>{setWorkspaceOpen(true);setWorkspaceView("experiences");setExperiencePage("postcard");});
    await id("postcardStyle").selectOption("stock-receipt");
    await page.evaluate(()=>PaperTicket.readyFonts());
    const trainBytes=await (await trainResponse).body();
    assert.equal(require("node:crypto").createHash("sha256").update(trainBytes).digest("hex"),"0af21a55ff001d0f9f67392b2a6e67fd8f59b04c541426e848410e294c83a24b");
    assert.ok(await page.evaluate(()=>[...document.fonts].some(f=>f.family.replace(/["']/g,"")==="RailSpecimenTrain"&&f.status==="loaded")));
    const picture=await page.evaluate(()=>{
      for (const [key,val] of Object.entries({From:"甲东",To:"乙南",Train:"G4508",Date:"2026-01-30",Price:"98.5",Departure:"08:38",Gate:"5B",Issuer:"纪念样张"}))
        document.getElementById("postcard"+key).value=val;
      document.getElementById("postcardFromLatin").value="Jiadong";document.getElementById("postcardToLatin").value="Yinan";
      for(const [k,v] of [["Car","08"],["Seat","017a"]]){
        const c=document.getElementById("postcard"+k);
        c.value="__other";document.getElementById("postcard"+k+"Other").value=v;
      }
      const c=document.getElementById("postcardPreview"),ctx=c.getContext("2d");
      const calls=[], fill=ctx.fillText;
      ctx.fillText=function(s,...args){calls.push([s,this.font]);return fill.call(this,s,...args);};
      try{drawPostcard();}finally{delete ctx.fillText;}
      return {png:c.toDataURL("image/png").split(",")[1],calls};
    });
    const printed=f=>picture.calls.filter(([,font])=>font.includes(f)).map(([s])=>s).join("");
    assert.equal(printed("RailSpecimenTrain"),"G4508");assert.ok(printed("RailSpecimenBody").includes("08:38"));assert.equal(printed("RailSpecimenFare"),"¥");
    assert.ok(picture.calls.some(([s,f])=>s==="检票：5B"&&!f.includes("RailSpecimen")));
    assert.ok(picture.calls.some(([s,f])=>s.includes("12306")&&!f.includes("RailSpecimen")));
    assert.ok(picture.calls.map(([s])=>s).join("").includes("Jiadong"));
    assert.ok(picture.calls.map(([s])=>s).join("").includes("017a"));
    assert.ok(picture.calls.map(([s])=>s).join("").includes("98.5"));
    if(output)fs.writeFileSync(path.join(output,"web-G4508.png"),Buffer.from(picture.png,"base64"));
    if(typeOnly){assert.deepEqual(crashes,[]);console.log("PASS: G4508, 08:38, 017a, 98.5 and ¥; train font bytes match 0.5.1.");return;}
    await page.evaluate(()=>fillPostcard({train:"G4508",date:"2026-01-30",from:"甲",to:"乙",departure:""},null));
    assert.equal(await id("postcardGate").inputValue(),"");assert.equal(await id("postcardDeparture").inputValue(),"");
    await page.evaluate(()=>{setExperiencePage("passport");document.getElementById("datedTimetable").open=true;});
    const search=async(d,n)=>{
      await id("datedTimetableDay").fill(d);await id("datedTimetableNumber").fill(n);
      await id("datedTimetableForm").evaluate(f=>f.requestSubmit());
    };
    await search("2022-01-01","G303");
    await page.waitForFunction(()=>document.querySelector("#datedTimetableStatus").textContent.includes("没有收录"));
    await page.waitForFunction(()=>document.querySelector("#datedCalendarStatus").textContent.includes("范围"));
    for(const [date,num,pattern] of [["2024-11-25","G1",/北京南/],["2025-10-01","Ｇ３３７",/北京西 → 珠海/],["2026-01-30","Ｇ３３７",/北京西 → 南昌西/],["2026-01-23","G303",/北京南 → 福州/],
      ["2026-01-26","G303",/北京西 → 香港西九龙/],["2026-01-27","G896",/香港西九龙/],["2026-01-26","G896",null],["2026-01-30","X999999",null],
      ["2026-12-02","D174",/西宁 → 攀枝花南/],["2026-11-24","G337",/北京西 → 南昌西/]]){
      await search(date,num);
      if(pattern){await id("datedCalendarResults").locator("strong").first().waitFor();assert.match(await id("datedCalendarResults").innerText(),pattern);}
      else await page.waitForFunction(()=>document.querySelector("#datedCalendarStatus").textContent.includes("没有找到"));
    }
    for(const [day,tag,start,end] of [["2026-01-30","jan30","北京南","福州"],["2026-03-28","mar28","北京西","香港西九龙"]]){
      await search(day,"Ｇ３０３");
      await id("datedTimetableLoad").waitFor({state:"visible"});
      const file=path.join(src,tag+"-rdat.json");
      if(tag==="jan30"){
        await id("datedTimetableFile").setInputFiles({name:"wrong.json",mimeType:"application/json",buffer:Buffer.from("{}")});
        await page.waitForFunction(()=>document.querySelector("#datedTimetableStatus").textContent.includes("大小"));
        await id("datedTimetableFile").setInputFiles(file);
      }else{
        const reqs=[];
        page.on("request",r=>{if(r.url().includes("/data/rdat.json"))reqs.push(r.url());});
        if(!process.env.ATLAS_LIVE_REFERENCE){
          await page.route("https://cdn.jsdelivr.net/gh/undef-i/CRTransfer@**/data/rdat.json*",r=>r.fulfill({status:503,body:"offline"}));
          await page.route("https://raw.githubusercontent.com/undef-i/CRTransfer/**/data/rdat.json",r=>r.fulfill({path:file,headers:{"access-control-allow-origin":"*","content-type":"application/json"}}));
        }
        await id("datedTimetableLoad").click();await id("datedTimetableResults").locator("strong").first().waitFor({timeout:process.env.ATLAS_LIVE_REFERENCE?180000:10000});
        assert.ok(reqs.length>=1&&reqs.length<=2);assert.ok(reqs.every(u=>!u.includes("G303")&&!u.includes(day)));
      }
      await id("datedTimetableResults").locator("strong").first().waitFor();
      assert.ok((await id("datedTimetableResults").innerText()).includes(`${start} → ${end}`));
      await id("datedCalendarResults").locator("strong").first().waitFor();
      assert.match(await id("datedCalendarResults").innerText(),/北京西 → 香港西九龙/);
      if(tag==="jan30")await id("datedSourceConflict").waitFor();
    }
    await page.reload({waitUntil:"domcontentloaded"});await page.evaluate(()=>{setWorkspaceOpen(true);setWorkspaceView("experiences");setExperiencePage("passport");document.getElementById("datedTimetable").open=true;});
    await page.route(/^https:\/\/(?:raw\.githubusercontent\.com|api\.github\.com|cdn\.jsdelivr\.net)\//,r=>r.abort());
    await search("2026-01-30","G303");await id("datedTimetableResults").locator("strong").first().waitFor();
    assert.ok((await id("datedTimetableResults").innerText()).includes("北京南 → 福州"));
    await id("datedSourceConflict").waitFor();
    assert.deepEqual(crashes,[]);console.log("PASS: card fields, two G337 routes, G303 calendar conflict, G896 weekday, current GTFS, unknown date, rejected file and offline cache; calendar="+(process.env.ATLAS_LIVE_CALENDAR?"live":"fixture")+", March CRTransfer="+(process.env.ATLAS_LIVE_REFERENCE?"live":"fixture")+".");
  }finally{await context.close();}
}).catch(e=>{console.error(e);process.exitCode=1;});
