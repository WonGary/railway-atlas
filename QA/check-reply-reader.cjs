// Local browser only. No account, real prompt, profile or API request.
"use strict";
const fs=require("node:fs"), path=require("node:path"), http=require("node:http"), assert=require("node:assert/strict");
const {chromium}=require("playwright-core");
const root=path.resolve(__dirname,"../Web"), photos=process.argv[2];
const code="原 67/68 → K67/68 → T167/168\n                    │\n                    └─ 2007 年：京九快速服务由新开的两对 Z 车承接";
const reply=["## 夜车安排","示例：比较出发和到达时段。","","夜车安排 | 对旅客的意义",":--- | ---",
  "晚饭后出发，次日早上到 | 到达后还有完整白天","较早出发，次日早上到 | `A\\|B` 可在同一格显示",
  "晚上出发，次日中午到 | **上午**用在路上","","```text",code,"```",
  "普通段落里的 A | B 不应变成表格。"].join("\n");
const unsafe='![外部图片](https://invalid.example/pixel) [外部](javascript:void) <img src=x> [凭据](https://u:p@example.com/)';
const mime={".js":"text/javascript",".mjs":"text/javascript",".css":"text/css",".html":"text/html",".json":"application/json",".wasm":"application/wasm",".png":"image/png",".svg":"image/svg+xml"};
const server=http.createServer((req,res)=>{
  const p=decodeURIComponent(new URL(req.url,"http://localhost").pathname), file=path.resolve(root,"."+p+(p.endsWith("/")?"index.html":""));
  if(!file.startsWith(root+path.sep)) {res.writeHead(404).end();return;}
  const s=fs.createReadStream(file); s.on("error",()=>res.writeHead(404).end());
  s.on("open",()=>{res.setHeader("content-type",mime[path.extname(file)]||"application/octet-stream");s.pipe(res);});
});
(async()=>{
  await new Promise(r=>server.listen(0,"127.0.0.1",r));
  const origin="http://127.0.0.1:"+server.address().port;
  let browser;
  try {
    browser=await chromium.launch({headless:true,executablePath:process.env.RAILWAY_BROWSER});
    const ctx=await browser.newContext({viewport:{width:390,height:844},hasTouch:true,serviceWorkers:"block"});
    await ctx.route("**/*",r=>r.request().url().startsWith(origin+"/")?r.continue():r.abort());
    await ctx.addInitScript(({reply})=>localStorage.setItem("railway-atlas-conversations",JSON.stringify([{role:"assistant",text:reply}])),{reply});
    const page=await ctx.newPage();page.setDefaultTimeout(5000);
    await page.goto(origin+"/",{waitUntil:"domcontentloaded"});
    await page.locator("#toggleAssistant").click();
    const card=page.locator("#conversation .message.assistant").first(),focus=card.getByRole("button",{name:"全屏阅读"});
    await focus.click();
    const dialog=page.locator("#replyReader[open]"), article=dialog.locator("article");
    assert.equal(await article.locator("thead th").count(),2);
    assert.deepEqual(await article.locator("tbody tr").allTextContents().then(rows=>rows.map(r=>r.trim().replace(/\n+/g,"/"))),
      ["晚饭后出发，次日早上到/到达后还有完整白天","较早出发，次日早上到/A|B 可在同一格显示","晚上出发，次日中午到/上午用在路上"]);
    assert.equal(await article.locator("pre code").textContent(),code+"\n");
    assert.equal(await article.locator("table").count(),1);
    assert(await article.locator("pre").evaluate(el=>getComputedStyle(el).whiteSpace==="pre" && el.scrollWidth>el.clientWidth));
    assert(await article.evaluate(el=>el.scrollWidth<=el.clientWidth+1));
    const selected=await article.locator("tbody td").first().evaluate(el=>{
      const r=document.createRange(); r.setStart(el.firstChild,0);r.setEnd(el.firstChild,3);
      const s=getSelection();s.removeAllRanges();s.addRange(r);return String(s);
    });assert.equal(selected,"晚饭后");
    await page.evaluate(()=>getSelection().removeAllRanges());
    const forbidden=await page.evaluate(source=>{
      const box=document.createElement("div");box.innerHTML=AtlasReply.html(source);
      return box.querySelectorAll("img,script,iframe,a").length;
    },unsafe);assert.equal(forbidden,0);
    if(photos){fs.mkdirSync(photos,{recursive:true});await page.screenshot({path:path.join(photos,"reply-reader.png")});}
    await dialog.getByRole("button",{name:"完成"}).click();
    assert.equal(await page.locator("#replyReader[open]").count(),0);
    assert(await focus.evaluate(el=>el===document.activeElement));
    const header=card.locator(".message-label"), opts={pointerType:"touch",pointerId:2,isPrimary:true,button:0,clientX:20,clientY:15};
    await header.dispatchEvent("pointerdown",opts);await header.dispatchEvent("pointermove",{...opts,clientY:40});
    await page.waitForTimeout(570);assert.equal(await page.locator("#replyReader[open]").count(),0);
    await header.dispatchEvent("pointerdown",opts);await dialog.waitFor();await header.dispatchEvent("pointerup",opts);
    await dialog.getByRole("button",{name:"完成"}).click();
    if(photos){
      await page.setViewportSize({width:1120,height:760});
      await page.goto(origin+"/ticket/",{waitUntil:"domcontentloaded"});
      for(const [id,value] of Object.entries({postcardFrom:"北京西",postcardTo:"南昌西",postcardTrain:"G337",postcardDate:"2026-05-07"})){
        await page.locator("#"+id).evaluate((el,v)=>{el.value=v;el.dispatchEvent(new Event("input",{bubbles:true}));},value);
      }
      await page.evaluate(async()=>{await document.fonts.ready;refreshPostcard();});
      await page.screenshot({path:path.join(photos,"postcard.png")});
    }
    console.log("PASS: saved answer → full screen, two columns / three rows, literal pipe, fenced tree, local overflow, selection, blocked external media, close+focus, cancelled drag, long press.");
  }finally{if(browser)await browser.close();server.closeAllConnections();await new Promise(r=>server.close(r));}
})().catch(e=>{console.error(e);process.exitCode=1;});
