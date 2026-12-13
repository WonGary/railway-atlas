// Run from any directory with playwright-core available. No external requests or user profile.
const fs=require("node:fs"),path=require("node:path"),assert=require("node:assert/strict");
const {chromium}=require("playwright-core"),root=path.resolve(__dirname,"../Web"),origin="http://127.0.0.1:18766";
const {boundaries,files}=JSON.parse(fs.readFileSync(path.join(root,"data/dated-calendar.json")));
const start=boundaries[0],last=new Date(boundaries.at(-1)+"T00:00:00Z");
last.setUTCDate(last.getUTCDate()-1);const end=last.toISOString().slice(0,10);
const editions=boundaries.length-1;assert.equal(Object.keys(files).filter(k=>/^cr\d+\.min\.csv$/.test(k)).length,editions);
const opts={headless:true};if(process.env.RAILWAY_BROWSER)opts.executablePath=process.env.RAILWAY_BROWSER;
const result={at:new Date().toISOString(),start,end,editions,viewports:[]},output=process.argv[2];
if(output&&fs.existsSync(output))throw Error("Receipt already exists");
(async()=>{
  const browser=await chromium.launch(opts);result.browser=browser.version();
  try{
    for(const width of [1440,390]){
      const ctx=await browser.newContext({viewport:{width,height:900},serviceWorkers:"block"});
      try{
        await ctx.route("**/*",async route=>{
          const u=new URL(route.request().url());if(u.origin!==origin)return route.abort();
          const f=path.resolve(root,"."+decodeURIComponent(u.pathname)+(u.pathname.endsWith("/")?"index.html":""));
          if(!f.startsWith(root+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:""});
          return route.fulfill({path:f});
        });
        const p=await ctx.newPage();p.setDefaultTimeout(5000);
        await p.goto(origin+"/guide/index.html#lines",{waitUntil:"domcontentloaded"});
        assert.match(await p.locator("#lines").innerText(),/14\/14 个站所，0\/13 个区间/);
        await p.locator('nav.contents a[href="#trains"]').click();
        const section=p.locator("#trains"), text=await section.innerText();
        assert(text.includes(start)&&text.includes(end)&&text.includes("本站日期"));
        assert(text.includes(new Intl.NumberFormat("zh-u-nu-hanidec").format(editions)+"期"));
        await section.locator('a[href$="#datedTimetable"]').click();
        await p.locator("#datedTimetableDay").waitFor({state:"visible"});
        assert(await p.locator("#datedTimetable").evaluate(n=>n.open));
        const hint=await p.locator("#datedTimetable .panel-note").first().innerText();
        assert(hint.includes(start)&&hint.includes(end));
        await p.locator('#datedTimetable a[href$="#trains"]').click();
        assert.equal(new URL(p.url()).hash,"#trains");
        assert.match(await p.locator("#trains h2").innerText(),/车次/);
        await p.goto(origin+"/guide/features.html?platform=web#feature-dates");
        assert.match(await p.locator("#feature-dates div:visible dd").innerText(),/不附全程地图/);
        result.viewports.push({width,guideToFormAndBack:true,platformEntry:true});
      }finally{await ctx.close();}
    }
  }finally{await browser.close();}
})().catch(e=>{result.error=e.message;process.exitCode=1;}).finally(()=>{
  if(output)fs.writeFileSync(output,JSON.stringify(result,null,2)+"\n",{flag:"wx"});
  console.log(JSON.stringify(result));
});
