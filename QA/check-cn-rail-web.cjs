// Run with playwright-core, an installed Chromium, and the shipped Web directory.
"use strict";
const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),http=require("node:http"),crypto=require("node:crypto");
const {chromium}=require("playwright-core"),root=path.resolve(process.env.ATLAS_WEB_ROOT||path.join(__dirname,"../Web"));
const prefix="/station-directory/rail-offline/",m=JSON.parse(fs.readFileSync(path.join(root,prefix,"packs.json")));
let poison="",deny=false,downloads=0,foreign=[];
let bad=Buffer.from("not JSON");
const invalidPath="data/rail/offline-detail/1-2-abcdef.json";
const srv=http.createServer((req,res)=>{
  const name=decodeURIComponent(new URL(req.url,"http://localhost").pathname),p=path.join(root,name.endsWith("/")?name+"index.html":name);
  if(name==="/qa/schema/")return res.setHeader("Content-Type","text/html; charset=utf-8").end('<meta charset="utf-8"><script src="pack.js"></script>');
  if(name==="/qa/schema/pack.js")return res.setHeader("Content-Type","text/javascript; charset=utf-8").end(fs.readFileSync(path.join(root,prefix,"pack.js")));
  if(name==="/qa/schema/packs.json")return res.setHeader("Content-Type","application/json").end(JSON.stringify({revision:m.revision,version:"qa",regions:{north:"北部"},cells:{
    "1/2":{region:"north",bytes:bad.length,path:invalidPath,sha256:crypto.createHash("sha256").update(bad).digest("hex")}}}));
  if(name==="/"+invalidPath)return res.end(bad);
  if(!p.startsWith(root+path.sep)||!fs.existsSync(p)){res.writeHead(404).end();return}
  if(/^\/data\/rail\/(?:detail|offline-detail)\/[\d-]+.*json$/.test(name))downloads++;
  if(deny){res.writeHead(503).end();return}
  let b=fs.readFileSync(p);if(name===poison){b=Buffer.from(b);b[0]^=1}
  res.setHeader("Content-Type",({".js":"text/javascript",".css":"text/css",".html":"text/html",".json":"application/json",".md":"text/plain"})[path.extname(p)]||"application/octet-stream");res.end(b)
});
const listen=()=>new Promise(ok=>srv.listen(0,"127.0.0.1",ok));
(async()=>{await listen();let browser;try{
  const url=`http://127.0.0.1:${srv.address().port}`,scope=url+prefix;
  browser=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER,headless:true});
  const ctx=await browser.newContext({viewport:{width:420,height:830}}),page=await ctx.newPage();
  page.on("request",r=>{if(!r.url().startsWith(url))foreign.push(r.url())});const errors=[];page.on("pageerror",e=>errors.push(String(e)));
  await page.goto(scope);await page.locator("#edition").filter({hasText:/\d+ 条线路或分段/}).waitFor({timeout:12000});
  await page.evaluate(async()=>{await navigator.serviceWorker.ready;if(!navigator.serviceWorker.controller)await new Promise(r=>navigator.serviceWorker.addEventListener("controllerchange",r,{once:true}))});
  // Never visited Ganquan or requested a detail cell before this offline reload.
  await ctx.setOffline(true);deny=true;await page.reload();const t=Date.now();
  await page.locator("#q").fill("甘其毛都");await page.getByRole("button",{name:"甘其毛都站 · 甘泉线",exact:true}).click();
  await page.locator("#title").filter({hasText:"甘泉线"}).waitFor();assert.match(await page.locator("#note").innerText(),/19/);
  assert.equal(await page.locator("#stops button").count(),20);assert.equal(downloads,0);
  const coldMs=Date.now()-t;if(process.env.ATLAS_SCREEN_DIR)await page.screenshot({path:path.join(process.env.ATLAS_SCREEN_DIR,"甘泉线-手机视口.png")});
  await ctx.setOffline(false);deny=false;
  const keys=Object.entries(m.cells).filter(([,e])=>e.region==="plateau").map(([k])=>k);assert(keys.length);
  await page.locator("#download").click();await page.locator("#region").selectOption("plateau");await page.locator("#go").click();
  await page.waitForFunction(n=>document.querySelector("#progress").textContent.includes(`${n}/${n}`),keys.length);
  const before=await page.evaluate(()=>RailOffline.active(true));assert.equal(Object.keys(before.cells).length,keys.length);
  const another=Object.entries(m.cells).find(([,e])=>e.region==="north");poison="/"+another[1].path;
  await page.locator("#region").selectOption("north");await page.locator("#go").click();await page.locator("#progress").filter({hasText:"校验失败"}).waitFor();
  assert.deepEqual(await page.evaluate(()=>RailOffline.active(true)),before);poison="";
  const malformed=await ctx.newPage();await malformed.goto(url+"/qa/schema/");
  for(const bytes of ["not JSON",'[[1,"","","","",0,0,1,1,"~~"]]']){
    bad=Buffer.from(bytes);await malformed.reload();
    assert.match(await malformed.evaluate(async()=>{try{await RailOffline.install("north");return "accepted"}catch(e){return e.message}}),/格式无效/);
    assert.deepEqual(await malformed.evaluate(()=>RailOffline.active(true)),before);
  }await malformed.close();
  await page.locator("#region").selectOption("all");await page.locator("#go").click();await page.waitForFunction(n=>document.querySelector("#progress").textContent.includes(`${n}/${n}`),Object.keys(m.cells).length,{timeout:100000});
  await ctx.setOffline(true);deny=true;await page.reload();const post=await page.evaluate(async()=>({all:Object.keys((await RailOffline.active()).cells).length,rows:(await RailOffline.cell("102/47")).length}));
  assert.equal(post.all,Object.keys(m.cells).length);assert(post.rows>0);assert.deepEqual(foreign,[]);assert.deepEqual(errors,[]);
  console.log(JSON.stringify({coldStationToLineMs:coldMs,stations:19,connection:1,failedUpdatePreservedPrior:true,malformedContentKeptInstalled:true,offlineReopen:post,externalRequests:foreign.length}));
}finally{if(browser)await browser.close();srv.close()}})().catch(e=>{console.error(e);process.exitCode=1});
