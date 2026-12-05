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
    if (typeOnly) {
      const localOrigin = new URL(url).origin;
      await context.route("**/*", route => new URL(route.request().url()).origin === localOrigin ? route.continue() : route.abort());
    }
    if(!typeOnly && !process.env.ATLAS_LIVE_CALENDAR)await page.route("https://raw.githubusercontent.com/gpx0214/gpx0214.github.io/**/js/*.csv*",route=>{
      const name=path.basename(new URL(route.request().url()).pathname);
      return route.fulfill({body:zlib.gunzipSync(fs.readFileSync(path.join(src,"calendar-inputs",name+".gz"))),
        headers:{"access-control-allow-origin":"*","content-type":"text/csv; charset=utf-8"}});
    });
    const fontDigests={
      Train:"c612d5dd00aff1185ea073c6b3de1e1963dce49a937e92cdabd6d725670fdddd",
      Body:"fe7a952163007876e8a3d4cd4ad3b9023c5a3769eac163bacac43f7d49b9ca8c",
      Fare:"a4e658217987de6c5851614e4757a5fe8f35a569063ffcb3abfb7866d4b23b7e"
    };
    const fontResponses=Object.keys(fontDigests).map(role=>{
      const path=new URL(`fonts/RailSpecimen${role}-Regular.ttf`,url).pathname;
      return page.waitForResponse(res=>new URL(res.url()).pathname===path && res.ok());
    });
    await page.goto(url.split("#")[0]+"#datedTimetable",{waitUntil:"domcontentloaded"});
    await id("datedTimetableNumber").waitFor({state:"visible"});
    assert.ok(await id("datedTimetable").evaluate(el=>el.open));
    assert.match(await id("datedTimetableDay").inputValue(),/^\d{4}-\d{2}-\d{2}$/);
    await page.evaluate(()=>{setWorkspaceOpen(true);setWorkspaceView("experiences");setExperiencePage("postcard");});
    await id("postcardStyle").selectOption("stock-receipt");
    await page.evaluate(()=>PaperTicket.readyFonts());
    const responses=await Promise.all(fontResponses);
    for(const [i,role] of Object.keys(fontDigests).entries()){
      const bytes=await responses[i].body();
      assert.equal(require("node:crypto").createHash("sha256").update(bytes).digest("hex"),fontDigests[role],role);
    }
    assert.ok(await page.evaluate(()=>[...document.fonts].some(f=>f.family.replace(/["']/g,"")==="RailSpecimenTrain"&&f.status==="loaded")));
    const picture=await page.evaluate(()=>{
      for (const [key,val] of Object.entries({From:"甲东",To:"乙南",Train:"C239",Date:"2026-01-30",Price:"98.5",Departure:"08:38",Gate:"5B",Issuer:"纪念样张"}))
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
    assert.equal(printed("RailSpecimenTrain"),"C239");assert.ok(printed("RailSpecimenBody").includes("08:38"));assert.equal(printed("RailSpecimenFare"),"¥");
    assert.ok(picture.calls.some(([s,f])=>s==="检票：5B"&&!f.includes("RailSpecimen")));
    assert.ok(picture.calls.some(([s,f])=>s.includes("12306")&&!f.includes("RailSpecimen")));
    assert.ok(picture.calls.map(([s])=>s).join("").includes("Jiadong"));
    assert.ok(picture.calls.map(([s])=>s).join("").includes("08车017号A"));
    assert.equal(await id("postcardSeatOther").inputValue(),"017a");
    assert.ok(picture.calls.map(([s])=>s).join("").includes("98.5"));
    if(output)fs.writeFileSync(path.join(output,"web-C239.png"),Buffer.from(picture.png,"base64"));
    const cases = [
      ["03","0022","硬卧","03车002号中铺"], ["06","12上","软卧","06车012号上铺"], ["加7","0183","硬卧","加7车018号上铺"],
      ["02","009d","硬卧代硬座","02车009号D"], ["04","019c","软卧代软座","04车019号C"], ["04","029","硬座","04车029号"],
      ["14","65","新空调硬座","14车065号"], ["02","009D","二等座","02车09D号"], ["15","06C","一等座","15车06C号"],
      ["2","9号","软座","02车009号"], ["4","65","新空调软座","04车065号"], ["08","017a","硬座","08车017号A"],
      ["加2","6下铺","软卧","加2车006号下铺"]
    ];
    const results = await page.evaluate(cases => cases.map(([coach,seat,seatClass]) => {
      const ride = {from:"甲东",to:"乙南",train:"D239",date:"2026-01-30",ticket:{coach,seat,seatClass}};
      fillPostcard(ride,null);
      const canvas = document.createElement("canvas"), ctx = canvas.getContext("2d");
      const calls = [], fill = ctx.fillText;
      ctx.fillText = function(text,...args) { calls.push([text,this.font]); return fill.call(this,text,...args); };
      const data = RailwayTicketFace.draw(ctx,"stock-blue",{},ride);
      function height(glyph, font) {
        ctx.font = font;
        const metrics = ctx.measureText(glyph);
        return metrics.actualBoundingBoxAscent + metrics.actualBoundingBoxDescent;
      }
      const sign = calls.find(([s])=>s==="号")[1];
      const digit = calls.find(([s,font])=>s==="0" && font.includes("RailSpecimenBody"))[1];
      const words = [seatClass, coach.startsWith("加") ? "加" : "", data.place.label.match(/[上中下]铺$/u)?.[0]].filter(Boolean);
      const captions = words.map(word=>{
        const font = calls.find(([s])=>s===word)[1];
        return {word,font,height:height(word,font)};
      });
      return {line:data.place.line,raw:data.seat,printed:calls.map(([s])=>s).join(""),
        captions,sign,signHeight:height("号",sign),digitHeight:height("0",digit),day:calls.find(([s])=>s==="日")?.[1],
        qr:RailwayTicketFace.ticketText(ride), summary:document.getElementById("groupSeatValue").textContent};
    }),cases);
    for (const [i,[,raw,,line]] of cases.entries()) {
      const result = results[i];
      assert.equal(result.raw,raw); assert.equal(result.line,line);
      assert.ok(result.printed.includes(line),line); assert.ok(result.summary.includes(line),line);
      assert.ok(result.qr.includes("席位："+line.split("车")[1]+"\n"),line);
      assert.equal(result.sign===result.day,line.endsWith("号"),line);
      if (!line.endsWith("号")) assert.ok(Math.abs(result.signHeight-result.digitHeight)<=2,
        `${line}: 号 ${result.signHeight}px, digit ${result.digitHeight}px`);
      for (const caption of result.captions) {
        assert.equal(caption.font,result.captions[0].font,caption.word);
        assert.ok(Math.abs(caption.height-result.digitHeight)<=2,
          `${line}: ${caption.word} ${caption.height}px, digit ${result.digitHeight}px`);
      }
    }
    if(typeOnly){assert.deepEqual(crashes,[]);console.log(`Rail Specimen 0.6.1 and ${cases.length} printed seat cases passed.`);return;}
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
