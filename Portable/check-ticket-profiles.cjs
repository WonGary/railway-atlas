// Synthetic profiles only; temporary browser context, loopback server, no public requests.
const assert=require("node:assert/strict"), fs=require("node:fs"), path=require("node:path");
const {withBrowser}=require("./check-history-network.cjs");
const folder=process.env.ATLAS_CARD_QA;
withBrowser(async({browser,url})=>{
  const ctx=await browser.newContext({serviceWorkers:"block",acceptDownloads:true}),page=await ctx.newPage();
  const failures=[];page.on("pageerror",e=>failures.push(e.message));page.on("dialog",d=>d.accept());
  await page.route("**/*",r=>new URL(r.request().url()).origin===new URL(url).origin?r.continue():r.abort());
  const click=id=>page.locator("#"+id).evaluate(e=>e.click());
  const set=(id,v,ev="input")=>page.locator("#"+id).evaluate((e,[v,ev])=>{e.value=v;e.dispatchEvent(new Event(ev,{bubbles:true}));},[v,ev]);
  const ready=()=>page.waitForFunction(()=>typeof state!=="undefined" && state.map && !!document.querySelector("#paperVaultSave")?.onclick);
  const receipt=()=>page.evaluate(()=>RailwayTicketFace.ticketText({}));
  async function initFields(){
    await page.evaluate(()=>{setWorkspaceView("experiences");setWorkspaceOpen(true);setExperiencePage("postcard");});
    await set("postcardStyle","stock-receipt","change");
    for(const [k,v] of Object.entries({From:"甲东",To:"乙南",Date:"2025-03-04",Train:"D3759",Departure:"15:06",Passenger:"",IdNo:"",TicketNo:"TEST1234567",Issuer:""}))await set("postcard"+k,v);
    await set("paperIssueDate","2025-03-03");
  }
  try{
    await page.goto(url,{waitUntil:"domcontentloaded"});await ready();await initFields();
    await set("paperVaultPass","synthetic-local-only-password");await set("paperVaultName","合成甲");
    await set("paperVaultID","TEST-PASSPORT-83");await set("paperVaultDoc","HZ");await click("paperVaultSave");
    await page.waitForFunction(()=>PaperVault.forReceipt()?.name==="合成甲");
    const text=await receipt();assert(text.includes("乘车人：合成甲") && text.includes("证件：TESTPASSPORT**") && !text.includes("TEST-PASSPORT-83"));
    assert(!(await page.evaluate(()=>JSON.stringify(localStorage))).match(/合成甲|TEST.PASSPORT|synthetic-local-only-password/));
    await set("postcardPassenger","自填");assert(!(await receipt()).includes("TESTPASSPORT"));
    await set("postcardPassenger","");await click("paperNamed");assert(!(await receipt()).includes("合成甲"));
    await click("paperNamed");await set("postcardStyle","stock-red","change");assert((await receipt()).includes("合成甲"));
    await page.reload({waitUntil:"domcontentloaded"});await ready();await initFields();
    assert(!(await receipt()).includes("合成甲"));await set("paperVaultPass","wrong-test-password");await click("paperVaultUnlock");
    await page.waitForFunction(()=>document.querySelector("#paperVaultStatus").textContent.startsWith("未解锁"));
    await set("paperVaultPass","synthetic-local-only-password");await click("paperVaultUnlock");
    await page.waitForFunction(()=>PaperVault.forReceipt()?.name==="合成甲");
    await set("paperVaultName","合成乙");await set("paperVaultID","TEST-REPLACED-01");await set("paperVaultPass","new-synthetic-passphrase");
    await click("paperVaultSave");await page.waitForFunction(()=>PaperVault.forReceipt()?.name==="合成乙");
    await click("paperVaultUse");assert(!(await receipt()).includes("合成乙"));await click("paperVaultDelete");
    assert.equal(await page.evaluate(()=>localStorage.getItem("railway-atlas-ticket-vault-v1")),null);
    await set("paperMiddleCode","00010");await set("paperPrintStation","上海自售");await page.waitForFunction(()=>document.querySelector("#paperStationPrefix").value==="30671");
    assert((await receipt()).includes("发售处：上海自售"));assert.equal(await page.locator("#postcardBottomNo").inputValue(),"306710001003031234567");
    await set("paperPrintStation","杭州东");await page.waitForFunction(()=>document.querySelector("#paperStationHint").textContent.includes("2 个站码"));
    assert.equal(await page.locator("#paperStationPrefix").inputValue(),"32001");
    assert.deepEqual(await page.locator("#paperStationChoice option").allTextContents(),["32001","90041"]);
    await set("paperStationChoice","90041","change");assert.equal(await page.locator("#paperStationPrefix").inputValue(),"90041");
    await set("paperPrintStation","北京西");await set("paperPrintStation","杭州东");
    await page.waitForFunction(()=>document.querySelector("#paperStationPrefix").value==="90041");
    await set("paperPrintStation","测试未知站");await page.waitForFunction(()=>document.querySelector("#paperStationHint").textContent.includes("未收录"));
    await set("paperPrintStation","北京西");await page.waitForFunction(()=>document.querySelector("#paperStationPrefix").value==="21152");
    const lastRow=()=>page.evaluate(()=>{
      const calls=[];
      const ctx=document.createElement("canvas").getContext("2d");
      // Observe actual emitted character outlines/text by proxying the two rendering primitives.
      const glyph=ctx.fillText.bind(ctx);ctx.fillText=function(s,...a){calls.push(s);return glyph(s,...a);};
      RailwayTicketFace.draw(ctx,document.querySelector("#postcardStyle").value,null,{});
      return calls.join("");
    });
    await set("paperDocument","JM","change");assert(!(await lastRow()).includes("JM"));
    await set("paperPrintStation","");assert((await lastRow()).includes("JM"));
    await set("postcardStyle","stock-red","change");await set("paperPrintStation","北京西");
    await page.waitForFunction(()=>document.querySelector("#paperStationPrefix").value==="21152");assert((await lastRow()).includes("JM"));
    await set("postcardStyle","stock-receipt","change");await set("paperDocument","HZ","change");await set("paperRegion","abc");
    assert((await lastRow()).includes("HZABC"));await set("paperDocument","","change");
    await page.evaluate(()=>{
      const original=Storage.prototype.setItem;
      Storage.prototype.setItem=function(k,v) {
        if(k==="railway-atlas-ticket-vault-v1")throw new DOMException("Synthetic quota failure","QuotaExceededError");
        return original.call(this,k,v);
      };
    });
    await set("paperVaultPass","synthetic-failure-password");await set("paperVaultName","合成丙");
    await set("paperVaultID","FAIL-CANARY-42");await click("paperVaultSave");
    await page.waitForFunction(()=>document.querySelector("#paperVaultStatus").textContent.includes("未写入明文"));
    assert(!(await page.evaluate(()=>JSON.stringify(localStorage))).match(/合成丙|FAIL-CANARY|failure-password/));
    assert(!(await receipt()).includes("合成丙"));await click("paperVaultLock");
    const fixtureDir=process.env.ATLAS_POINTS_FIXTURES;
    if(fixtureDir) {
      for(const file of ["ledger.csv","passport.csv","older-ledger.csv","older-candidates.csv"].filter(f=>fs.existsSync(path.join(fixtureDir,f)))) {
        await page.evaluate(()=>document.getElementById("appToast").textContent="");
        await page.locator("#importPassport").setInputFiles(path.join(fixtureDir,file));
        await page.waitForFunction(()=>state.journeys.length===8 && /已导入|没有可写入/.test(document.getElementById("appToast").textContent));
        assert.deepEqual(await page.evaluate(()=>state.journeys.filter(personalPassenger).map(r=>r.train)),["G123","K12","G125","D99","D7","D8"]);
      }
    }
    if(folder){
      fs.mkdirSync(folder,{recursive:true});
      for(const [train,time,ink] of [["D3759","15:06","tall"],["K8418","08:43","compact"],["G7248","13:14","tall"],["1461","20:29","compact"]]){
        await set("postcardTrain",train);await set("postcardDeparture",time);await set("ticketBottomInk",ink,"change");
        await page.waitForFunction(t=>!document.querySelector("#downloadPostcard").disabled && RailwayTicketFace.readData({}).train===t,train);
        const [file]=await Promise.all([page.waitForEvent("download"),click("downloadPostcard")]);await file.saveAs(path.join(folder,`web-${train}.png`));
      }
    }
    // 手填出票站和第 6–10 位只对原行程有效：从护照带入另一程后，两者随新行程
    await set("paperPrintStation","上海自售");await set("paperMiddleCode","00010");
    await page.waitForFunction(()=>document.querySelector("#paperStationPrefix").value==="30671");
    await page.evaluate(()=>fillPostcard({train:"D174",from:"陇南",to:"广元",date:"2026-11-26",departure:"13:22"},null));
    await page.waitForFunction(()=>document.querySelector("#paperStationPrefix").value==="45231");
    assert.equal(await page.locator("#paperPrintStation").inputValue(),"陇南");
    assert.equal(await page.locator("#paperMiddleCode").inputValue(),await page.evaluate(()=>TicketSaleCode.generate("陇南|广元|2026-11-26|D174")));
    // 载入收藏会保留那张票的出票站和售票码；再从护照带入另一程，仍随新行程
    await page.evaluate(()=>applyPostcardCollection({fields:{postcardFrom:"上海虹桥",postcardTo:"杭州东",postcardDate:"2026-09-02",postcardTrain:"G7311",
      paperPrintStation:"上海自售",paperStationPrefix:"30671",paperMiddleCode:"00010"}}));
    assert.equal(await page.locator("#paperStationPrefix").inputValue(),"30671");
    assert.equal(await page.locator("#paperMiddleCode").inputValue(),"00010");
    await page.evaluate(()=>fillPostcard({train:"G337",from:"北京西",to:"南昌西",date:"2026-12-03",departure:"08:05"},null));
    await page.waitForFunction(()=>document.querySelector("#paperStationPrefix").value==="21152");
    assert.equal(await page.locator("#paperMiddleCode").inputValue(),await page.evaluate(()=>TicketSaleCode.generate("北京西|南昌西|2026-12-03|G337")));
    // 拍票识别读出原票上、下票号：原样使用，不再随机；换到没有原票号的行程后重新生成
    await page.evaluate(()=>reviewPaperTicket({train:"G337",from:"北京西",to:"南昌西",date:"2026-12-03",departure:"08:05",
      ticket:{printedNumber:"Z012345",printedSerial:"21152320041203Z012345"}}));
    await page.waitForFunction(()=>document.querySelector("#postcardBottomNo").value==="21152320041203Z012345");
    assert.equal(await page.locator("#postcardTicketNo").inputValue(),"Z012345");
    assert.equal(await page.locator("#paperMiddleCode").inputValue(),"32004");
    await page.waitForFunction(()=>document.querySelector("#paperPrintStation").value==="北京西");
    await page.evaluate(()=>reviewPaperTicket({train:"G337",from:"北京西",to:"南昌西",date:"2026-12-03",departure:"08:05",
      ticket:{printedNumber:"A000001",printedSerial:"21152320041203Z012345"}}));
    await page.waitForFunction(()=>document.querySelector("#postcardBottomNo").value==="21152320041203Z012345" && !document.querySelector("#linkTicketNumbers").checked);
    await page.evaluate(()=>{document.querySelector("#linkTicketNumbers").checked=true;fillPostcard({train:"D174",from:"陇南",to:"广元",date:"2026-11-26",departure:"13:22"},null);});
    await page.waitForFunction(()=>document.querySelector("#paperStationPrefix").value==="45231");
    assert.equal(await page.locator("#paperMiddleCode").inputValue(),await page.evaluate(()=>TicketSaleCode.generate("陇南|广元|2026-11-26|D174")));
    assert.deepEqual(failures,[]);console.log("PASS Web: encrypted save, fresh page, wrong key, unlock, replace, disable and delete; masked QR, manual overrides, station codes, printed JM/HZ, four rendered services.");
  }finally{await ctx.close();}
}).catch(e=>{console.error(e);process.exitCode=1;});
