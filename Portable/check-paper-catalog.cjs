const assert = require("node:assert/strict");
const {withBrowser} = require("./check-history-network.cjs");
const fs = require("node:fs");
const path = require("node:path");

withBrowser(async ({browser,url}) => {
  const ctx=await browser.newContext({serviceWorkers:"block",viewport:{width:1360,height:950},acceptDownloads:true});
  // Repeated pixel reads may switch Chromium from GPU to CPU antialiasing.
  // Use its readback surface from the first draw so the comparison measures glyphs.
  await ctx.addInitScript(()=>{
    const get=HTMLCanvasElement.prototype.getContext;
    HTMLCanvasElement.prototype.getContext=function(kind,options){
      return get.call(this,kind,this.id==="postcardPreview" && kind==="2d" ? {...options,willReadFrequently:true} : options);
    };
  });
  const page=await ctx.newPage();
  const errors=[];
  page.on("pageerror",e=>errors.push(e.message));
  const id=name=>page.locator("#"+name);
  async function editor() {
    await page.evaluate(()=>{setWorkspaceOpen(true);setWorkspaceView("experiences");setExperiencePage("postcard");document.querySelectorAll('[data-experience-page="postcard"] details.field-group[data-group]').forEach(d=>{d.open=true;});});
    for (const [key,val] of Object.entries({From:"陇南",To:"广元",Train:"D174",Date:"2025-09-17",Price:"77.70"}))
      await id("postcard"+key).fill(val);
    await page.evaluate(()=>{document.querySelector(".serial-parts").open=true;});
  }
  async function search(term,expected) {
    await id("ticketSeatSearch").fill(term);
    await id("ticketSeatResults").getByRole("button",{name:expected,exact:true}).click();
    assert.equal(await id("postcardSeatClass").inputValue(),expected);
  }
  const payload=()=>page.evaluate(()=>RailwayTicketFace.ticketText(null));
  const ink=()=>page.evaluate(()=>{
    const canvas=document.getElementById("postcardPreview");
    const c=canvas.getContext("2d");
    return [[256,49,127,46],[25,165,165,31]].map(([x,y,w,h])=>{
      const a=c.getImageData(x*2,y*2,w*2,h*2).data;
      // The pale gradient can differ by one RGB level between readbacks. Hash
      // printed pixels only, including their positions, to catch outline drift.
      let hash=0;
      for(let i=0;i<a.length;i+=4) {
        const printed=Math.max(a[i],a[i+1],a[i+2])<128;
        hash=(Math.imul(hash,31)+Number(printed))|0;
      }
      return hash;
    });
  });
  try {
    await page.goto(url,{waitUntil:"domcontentloaded"});
    await editor();
    await page.evaluate(() => PaperTicket.readyFonts());
    const watermarkCheck = await page.evaluate(() => {
      const style = document.getElementById("postcardStyle"), side = document.getElementById("paperSide");
      const field = document.getElementById("postcardWatermark"), canvas = document.getElementById("postcardPreview");
      const context = canvas.getContext("2d"), fill = context.fillText;
      const original = [style.value, side.value, field.value];
      const retired = /纪念样张[\s·]*不可乘车或报销|不可报销或乘车|纪念图\s*\/\s*SAMPLE/u;
      const leaked = [], text = [];
      let faces = 0, customDrawn = false;
      context.fillText = function (value, ...args) {
        text.push(String(value));
        return fill.call(this, value, ...args);
      };
      try {
        for (const option of style.options) {
          style.value = option.value;
          for (const face of option.value.startsWith("stock-") ? ["front", "back"] : ["front"]) {
            side.value = face;
            for (const old of ["", "纪念图 / SAMPLE", "纪念样张 · 不可乘车或报销"]) {
              field.value = old;
              text.length = 0;
              drawPostcard();
              if (text.some(line => retired.test(line))) leaked.push(option.value + "/" + face);
            }
            faces++;
          }
        }
        style.value = "red"; field.value = "京广旅行手记"; text.length = 0;
        drawPostcard(); customDrawn = text.includes(field.value);
      } finally {
        delete context.fillText;
        [style.value, side.value, field.value] = original;
        drawPostcard();
      }
      return { faces, leaked, customDrawn };
    });
    assert.deepEqual(watermarkCheck.leaked, []);
    assert.ok(watermarkCheck.customDrawn);
    console.log(`PASS ${watermarkCheck.faces} 个票面或票背，空白和旧草稿均无预设水印，自定义文字可绘制`);
    const typography = await page.evaluate(() => {
      const ctx = document.createElement("canvas").getContext("2d");
      const width = (text, role, field) => PaperTicket.row(ctx,[{text,role,field}],0,0,100,500,"left","#000");
      return {
        loaded:Array.from(document.fonts, f => f.status === "loaded" ? f.family : "").filter(Boolean),
        year:width("2026","body","year"), train:width("7777","train","trainCode"),
        trainNarrow:width("1111","train","trainCode"),clock:width("08:38","body","time"),
        time:width("7777","body","time"), fare:width("7777","body","fare")
      };
    });
    for (const family of ["AtlasTicketSong","AtlasTicketHei","RailSpecimenTrain","RailSpecimenBody","RailSpecimenFare"]) assert.ok(typography.loaded.includes(family),family);
    // All numbers in a face have equal advance; old widths of .45/.50 em no longer apply.
    assert.ok(Math.abs(typography.year-202)<.1);
    assert.ok(Math.abs(typography.train-(4*59.7+3*3.8))<.15);
    assert.equal(typography.trainNarrow,typography.train);
    assert.ok(typography.time > typography.year && typography.fare > typography.time);
    assert.ok(Math.abs(typography.clock-(202+23.5+4*3.5))<.15);
    await search("ＹＷ","硬卧");
    await id("postcardSeat").selectOption("03中铺");
    assert.ok((await payload()).includes("席位：003号中铺"));
    await search("gaobao","高级软卧");
    await search("天山号","高级软卧双人间");
    await search("D","优选一等座");
    await search("自由席","自由席");
    assert.ok((await payload()).includes("席位：不对号入座\n"));
    await search("WZ","无座");
    await id("ticketSeatSearch").fill("我的旧票席别");
    await id("ticketSeatResults").getByRole("button").click();
    assert.ok((await payload()).includes("席别：我的旧票席别\n"));
    const catalog=await page.evaluate(()=>({codes:TicketStockCatalog.codes,entries:TicketStockCatalog.seats,
      options:Array.from(document.querySelector("#postcardSeatClass").options,o=>o.value)}));
    for(const name of Object.values(catalog.codes)) assert.ok(catalog.options.includes(name),name);
    assert.equal(new Set(catalog.entries.map(x=>x[1])).size,catalog.entries.length);
    assert.equal(await id("postcardNotice").inputValue(),"买票请到12306 发货请到95306");
    assert.equal(await id("postcardNotice2").inputValue(),"中国铁路祝您旅途愉快");
    await id("paperDocument").selectOption("JM");await id("postcardIdNo").fill("123456789012345678");
    assert.match(await payload(),/证件：1234567890\*\*\*\*5678/);
    await id("paperDocument").selectOption("HZ");await id("paperRegion").fill("hkg");await id("postcardIdNo").fill("E12345678");
    assert.match(await payload(),/证件：E123456\*\*\n证件类型：HZHKG/);
    await id("paperNamed").uncheck();assert.doesNotMatch(await payload(),/证件：|证件类型：|乘车人：/);
    assert.doesNotMatch(await payload(),/检票：/);
    for(const [kind,phrase] of [["乘车票","限乘当日当次车"],["退票费凭证","退票费"],["报销凭证","仅供报销使用"],["通票",""],["中转签证",""]]){
      await id("paperKind").selectOption(kind);
      assert.equal((await payload()).split("\n").find(l=>l.startsWith("票面用语：")) || "",phrase ? "票面用语："+phrase : "");
      assert.equal(await page.locator('#postcardMarks input[value="网"]').isEnabled(),["乘车票","通票","中转签证"].includes(kind));
    }
    await id("postcardTicketNo").fill("9");assert.ok((await id("postcardBottomNo").inputValue()).endsWith("9"));
    await id("paperSuffix").selectOption("full");await id("postcardTicketNo").fill("ABC123456789");
    assert.ok((await id("postcardBottomNo").inputValue()).endsWith("ABC123456789"));
    await id("paperSuffix").selectOption("tail");
    await id("postcardTicketNo").fill("A000007");
    await page.evaluate(()=>{document.querySelector(".serial-parts").open=true;});
    assert.match(await id("paperMiddleCode").inputValue(),/^(0[0-9]|1[0-9]|3[0-9])(0(0[1-9]|[1-9][0-9])|1[0-9]{2}|200)$/);
    await id("paperMiddleCode").fill("00010");
    await id("paperPrintStation").fill("北京西站");
    await page.waitForFunction(() => document.getElementById("paperStationPrefix").value==="21152");
    await id("paperPrintStation").fill("杭州东");
    await page.waitForFunction(() => document.getElementById("paperStationHint").textContent.includes("2 个站码"));
    assert.ok((await id("postcardBottomNo").inputValue()).startsWith("3200100010"));
    await id("paperPrintStation").fill("测试未知站");
    await page.waitForFunction(() => document.getElementById("paperStationHint").textContent.includes("未收录"));
    await id("paperStationPrefix").fill("12345");
    await id("paperIssueDate").fill("2026-10-15");
    assert.equal(await id("postcardBottomNo").inputValue(),"12345000101015A000007");
    await id("paperDateCode").fill("1101");
    assert.equal(await id("postcardBottomNo").inputValue(),"12345000101101A000007");
    await id("paperDateCode").fill("");
    await id("paperIssueDate").fill("");
    assert.equal(await id("postcardBottomNo").inputValue(),"12345000100917A000007");
    await id("paperStationPrefix").fill("1234");
    assert.equal(await id("postcardBottomNo").inputValue(),"");
    assert.match(await id("paperSerialStatus").textContent(),/五位数字/);
    await id("linkTicketNumbers").uncheck();
    await id("postcardBottomNo").fill("手填原票号");
    await id("randomTicketNumbers").click();
    assert.equal(await id("postcardBottomNo").inputValue(),"手填原票号");
    await id("linkTicketNumbers").check();
    await id("paperStationPrefix").fill("12345");
    await id("linkTicketNumbers").uncheck();
    assert.equal(await id("postcardBottomNo").inputValue(),"手填原票号");
    await id("linkTicketNumbers").check();
    await id("paperMiddleCode").fill("123");
    assert.equal(await id("postcardBottomNo").inputValue(),"");
    await id("paperMiddleCode").fill("00010");
    await id("paperDateCode").fill("123");
    assert.equal(await id("postcardBottomNo").inputValue(),"");
    await id("paperDateCode").fill("");
    await id("postcardTicketNo").fill("");
    assert.equal(await id("postcardBottomNo").inputValue(),"");
    await id("postcardTicketNo").fill("A000007");
    await id("paperNoticePreset").selectOption("ferry");assert.ok(!await id("paperFrame").isChecked());
    await id("paperKind").selectOption("报销凭证");await id("paperNoticePreset").selectOption("classic");
    await id("postcardSeatClass").selectOption("硬卧");await id("postcardSeat").selectOption("07下铺");
    const original=await ink();
    async function fonts() {
      await page.evaluate(()=>{setWorkspaceView("settings");document.getElementById("ticketTypeSettings").open=true;});
      await id("ticketDigit").selectOption("7");
    }
    async function deform(group) {
      await id("ticketDigitGroup").selectOption(group);
      const [x,y]=await page.evaluate(g=>TicketStockCatalog.digits[g]["7"][0][0],group);
      const canvas=id("ticketDigitCanvas");await canvas.scrollIntoViewIfNeeded();
      const box=await canvas.boundingBox();
      await page.mouse.move(box.x+(x+10)*box.width/100,box.y+(y+6)*box.height/112);
      await page.mouse.down();await page.mouse.move(box.x+box.width*.65,box.y+box.height*.53,{steps:5});await page.mouse.up();
    }
    await fonts();await deform("train");
    const trainChanged=await ink();assert.notEqual(trainChanged[0],original[0]);assert.equal(trainChanged[1],original[1]);
    await id("ticketDigitReset").click();assert.deepEqual(await ink(),original);
    await deform("body");
    const bodyChanged=await ink();assert.equal(bodyChanged[0],original[0]);assert.notEqual(bodyChanged[1],original[1]);
    await page.reload({waitUntil:"domcontentloaded"});await editor();
    await id("postcardTicketNo").fill("A000007");
    await id("paperStationPrefix").fill("12345");
    await id("paperDocument").selectOption("HZ");await id("paperRegion").fill("hkg");
    await id("postcardIdNo").fill("E12345678");await id("paperNamed").uncheck();
    await id("postcardSeatClass").selectOption("硬卧");await id("postcardSeat").selectOption("07下铺");
    assert.deepEqual(await ink(),bodyChanged);
    await fonts();await id("ticketDigitReset").click();assert.deepEqual(await ink(),original);
    await id("ticketBodyFont").selectOption("kai");await page.reload({waitUntil:"domcontentloaded"});
    assert.equal(await id("ticketBodyFont").inputValue(),"kai");
    await editor();
    const dir=process.env.ATLAS_CARD_QA;
    if(dir) {
      await id("postcardStyle").selectOption("stock-red");await id("paperSide").selectOption("back");
      await id("paperStripe").check();
      const start=page.waitForEvent("download");await id("downloadPostcard").click();
      await (await start).saveAs(path.join(dir,"red-back.png"));
      fs.writeFileSync(path.join(dir,"seat-catalog-check.json"),JSON.stringify({entries:catalog.entries.length,codes:Object.keys(catalog.codes).length,original,trainChanged,bodyChanged},null,2));
    }
    assert.deepEqual(errors,[]);
    console.log(`PASS ${catalog.entries.length} 席别、${Object.keys(catalog.codes).length} 代码、票种、实名、单字编辑、跨刷新及背面导出`);
  } finally { await ctx.close(); }
}).catch(e=>{console.error(e);process.exitCode=1;});
