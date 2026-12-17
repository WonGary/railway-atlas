// node QA/station-history.cjs <public CSV cache> <new receipt> [running Web origin]
const fs=require("node:fs"),path=require("node:path"),assert=require("node:assert/strict");
const {createHash}=require("node:crypto"),{chromium}=require("playwright-core");
const [archive,receipt,liveOrigin]=process.argv.slice(2);
const root=path.resolve(__dirname,"../Web"),origin=liveOrigin||"http://127.0.0.1:32715";
const hash=b=>createHash("sha256").update(b).digest("hex");
const meta=JSON.parse(fs.readFileSync(path.join(root,"data/dated-calendar.json")));
const pins=new Map();
for(const name of ["station.min.csv","cr260126.min.csv","cr260415.min.csv"]){
  const bytes=fs.readFileSync(path.join(archive,name)),pin=meta.files[name];
  assert.equal(hash(bytes),pin.sha256);
  pins.set(`https://raw.githubusercontent.com/${meta.repository}/${meta.commit}/js/${name}?blob=${pin.blob}`,bytes);
}
const evidence={start:new Date().toISOString(),origin,liveHTTP:Boolean(liveOrigin),
  assets:Object.fromEntries(["dated-calendar.js","station-board.js","station-directory/panel.js","sw.js"].map(n=>[n,hash(fs.readFileSync(path.join(root,n)))])),
  cases:[],pageErrors:[]};
const types={".html":"text/html; charset=utf-8",".js":"text/javascript",".mjs":"text/javascript",".json":"application/json",".css":"text/css",".svg":"image/svg+xml",".png":"image/png",".wasm":"application/wasm"};
const samples=[
  {name:"青岛机场",train:"G6976",day:"2026-05-07",message:"1 次排图停靠",stops:["14:52 到 / 14:54 开"],origin:"2026-05-07",length:14},
  {name:"红岛",train:"G6976",day:"2026-05-07",message:"未列 2026-05-07 在红岛停靠",stops:[],origin:"2026-05-07",length:14},
  {name:"青岛北",train:"G6976",day:"2026-05-07",message:"2 次排图停靠",stops:["青岛北（第 1 次）","青岛北（第 2 次）"],origin:"2026-05-07",length:14},
  {name:"太原",train:"Z21",day:"2026-05-07",message:"1 次排图停靠",stops:["00:12 到 / +1日 00:20 开"],origin:"2026-05-06"},
  {name:"太原",train:"Z21",day:"2026-04-15",message:"1 次排图停靠",stops:["00:12 到"],origin:"2026-04-14"},
  {name:"红岛",train:"G6976",day:"2023-07-09",message:"未收录所选日期",stops:[]},
  {name:"青岛机场",train:"G999999",day:"2026-05-07",message:"没有查到",stops:[]}
];
async function check(page,sample,width){
  const {name,train,day}=sample;
  const workspace=page.locator("#toggleWorkspace");
  if(await workspace.getAttribute("aria-expanded")!=="true")await workspace.click();
  await page.locator("button[data-view=stations]").click();
  await page.locator("#stationSearch").fill(name);
  await page.locator(`#directoryList [data-station="${name}"]`).click();
  const panel=page.locator(`#infoContent [data-station-directory="${name}"]`),date=panel.locator('input[type=date]');
  await date.fill(day);
  await date.press("Tab");
  const group=panel.locator('[data-directory-group="trains"]'),head=group.locator(":scope > summary");
  if(!await group.evaluate(e=>e.open))await head.click();
  assert.match(await head.innerText(),/当天无快照/);
  const search=group.locator("input[type=search]");
  await search.fill(train);
  await group.getByRole("button",{name:"查本站历史车次"}).click();
  const status=group.getByRole("status");
  await status.filter({hasText:sample.message}).waitFor({timeout:6000});
  const text=await group.innerText(),jumps=group.getByRole("button",{name:/始发的完整排图/});
  const row={station:name,train,day,width,status:await status.innerText(),stops:await group.locator("[role=status] + div p").allInnerTexts(),jumps:await jumps.allInnerTexts()};
  evidence.cases.push(row);
  for(const expected of sample.stops)assert(text.includes(expected),text);
  if(!sample.origin){assert.equal(await jumps.count(),0);return;}
  await group.getByRole("button",{name:`查看 ${sample.origin} 始发的完整排图`}).click();
  assert.equal(await page.locator("#datedTimetableDay").inputValue(),sample.origin);
  assert.equal(await page.locator("#datedTimetableNumber").inputValue(),train);
  await page.locator("#datedCalendarStatus").filter({hasText:sample.origin+" 始发"}).waitFor();
  const list=page.locator("#datedCalendarResults tbody tr");
  row.fullStops=await list.allInnerTexts();
  if(sample.length)assert.equal(row.fullStops.length,sample.length);
  if(train==="G6976"){
    assert(row.fullStops[0].includes("青岛北（第 1 次）"));
    assert(row.fullStops.at(-1).includes("青岛北（第 2 次）"));
    assert(!row.fullStops.some(s=>s.includes("红岛")));
  }
}
async function run(){
  if(fs.existsSync(receipt))throw Error("请选择新的回执路径");
  const browser=await chromium.launch({headless:true,executablePath:process.env.RAILWAY_BROWSER||"/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
    args:["--disable-sync","--no-proxy-server","--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost, EXCLUDE 127.0.0.1"]});
  try{
    evidence.browser=browser.version();
    for(const width of [1440,390]){
      const context=await browser.newContext({viewport:{width,height:width===390?844:900},serviceWorkers:"block",locale:"zh-CN"});
      await context.route("**/*",async route=>{
        const url=new URL(route.request().url());
        if(pins.has(url.href))return route.fulfill({body:pins.get(url.href),headers:{"Access-Control-Allow-Origin":"*","Content-Type":"text/plain"}});
        if(url.origin!==origin)return route.abort();
        if(liveOrigin)return route.continue();
        const file=path.resolve(root,"."+decodeURIComponent(url.pathname==="/"?"/index.html":url.pathname));
        if(!file.startsWith(root+path.sep)||!fs.statSync(file,{throwIfNoEntry:false})?.isFile())return route.fulfill({status:404,body:""});
        return route.fulfill({path:file,contentType:types[path.extname(file)]||"application/octet-stream"});
      });
      const page=await context.newPage();
      page.setDefaultTimeout(6000);page.on("pageerror",err=>evidence.pageErrors.push(err.message));
      await page.goto(origin,{waitUntil:"domcontentloaded"});
      for(const sample of samples)await check(page,sample,width);
      await context.close();
    }
    assert.equal(evidence.pageErrors.length,0);
    evidence.passed=true;
  }catch(error){evidence.error=error.message;throw error;}
  finally{
    await browser.close();evidence.end=new Date().toISOString();
    fs.writeFileSync(receipt,JSON.stringify(evidence,null,2)+"\n",{flag:"wx"});
  }
}
run().then(()=>console.log(`${evidence.cases.length} 组车站与日期查询通过`)).catch(error=>{console.error(error.message);process.exitCode=1;});
