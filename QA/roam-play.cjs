// node QA/roam-play.cjs http://127.0.0.1:18773/ path/to/screens
const assert = require("node:assert/strict"), path=require("node:path");
const {chromium}=require("playwright-core");
const [url,out]=process.argv.slice(2);
const catalog=require("../Web/games/chronology.json");
const shots=async(page,label)=>{if (out) await page.locator(".left-rail").screenshot({path:path.join(out,label+".png")})};
const clock=text=>{const [,day,h,m]=text.match(/(?:\+(\d+)日 )?(\d\d):(\d\d)/);return Number(day||0)*1440+Number(h)*60+Number(m);};
async function exercise(browser,width){
 const context=await browser.newContext({viewport:{width,height:width>500?900:844},hasTouch:width<500,isMobile:width<500,serviceWorkers:"allow"});
 const errors=[];
 try{
 const p=await context.newPage();
 p.setDefaultTimeout(11000);
 p.on("pageerror",e=>{errors.push(e.message);console.error(e.stack)});
 await p.clock.setFixedTime(new Date("2026-11-28T03:40:00Z"));
 await context.route(/^https:\/\//,r=>r.abort());
 await p.goto(url+"#rail-detective",{waitUntil:"domcontentloaded"});
 await p.waitForFunction(()=>globalThis.RoamFeed?.complete);
 const panel=id=>p.locator('[data-experience-page="'+id+'"]');
 const open=id=>p.locator('[data-experience="'+id+'"]').click();
 const detect=panel("rail-detective");
 await detect.getByLabel("侦探模式").selectOption("challenge");
 assert.equal(await detect.locator(".quiz-choice").count(),6);
 assert.match(await detect.innerText(),/停站示意/);
 const picture=await detect.locator("canvas").evaluate(node=>{const ctx=node.getContext("2d");const data=ctx.getImageData(0,0,node.width,node.height).data;
 let n=0;for(let i=0;i<data.length;i+=4)if(data[i]>180&&data[i+1]>150)n++;return n});
 assert.ok(picture>100);
 await shots(p,"detective-"+width);
 await detect.getByText("给我一条线索").click();
 const first=await detect.locator("canvas").evaluate(c=>c.toDataURL());
 await detect.getByText("换条线路").click();
 assert.notEqual(await detect.locator("canvas").evaluate(c=>c.toDataURL()),first);
 await open("rail-puzzle");
 const puzzle=panel("rail-puzzle");
 for(const n of [4,9,12]) {
   await puzzle.getByLabel("拼图难度").selectOption(String(n));
   assert.equal(await puzzle.locator(".quiz-choice").count(),n);
 }
 for(let i=0;i<3;i++)await puzzle.getByText("提示下一站").click();
 assert.equal(await puzzle.locator(".puzzle-strip button").count(),3);
 await shots(p,"puzzle-"+width);
 await puzzle.getByText("撤回一站").click();
 assert.equal(await puzzle.locator(".puzzle-strip button").count(),2);
 await open("rail-daily");
 const daily=panel("rail-daily");
 await daily.locator(".dispatch-ticket").first().waitFor();
 await shots(p,"transfer-"+width);
 for(const [i,[x,y]] of [[0,0],[1,1],[1,1]].entries()){
   const tickets=daily.locator(".dispatch-ticket");
   assert.equal(await tickets.count(),6);
   if(i===0){
     await tickets.filter({hasText:"G2056"}).click();await tickets.filter({hasText:"G958"}).click();await daily.getByText("确定行程").click();
     assert.match(await daily.innerText(),/已经开走/);
   }
   await tickets.nth(x).click();await tickets.nth(3+y).click();await daily.getByText("确定行程").click();
   assert.match(await daily.innerText(),/选对了/);
   if(i<2)await daily.getByText("下一关").click();
 }
 await daily.getByLabel("每日玩法").selectOption("practice");
 for(let n=0;n<5;n++){
   const rows=await daily.locator(".call-sheet div").evaluateAll(rows=>rows.map(row=>[...row.querySelectorAll("span")].map(s=>s.textContent)));
   const first=clock(rows[0][1]),last=clock(rows.at(-1)[0]),dwell=rows.slice(1,-1).map(([a,b])=>clock(b)-clock(a));
   const answer=rows.length===1?first-last:n===3?Math.max(0,...dwell):last-first-(n===4?dwell.reduce((a,b)=>a+b,0):0);
   if(n===2)await shots(p,"daily-"+width);
   await daily.locator("input").fill(String(answer)); await daily.getByText("提交答案").click();
   assert.match(await daily.innerText(),/答对了/);
   if(n<4)await daily.getByText("下一题").click();
 }
 assert.match(await daily.innerText(),/五题完成/);
 await open("history");const history=panel("history");
 await history.locator('[data-h=region] option[value=shanghai]').waitFor({state:"attached"});
 for(const city of catalog.cities.filter(c=>c.file)){
   await history.locator("[data-h=region]").selectOption(city.id);
   await p.waitForFunction(name=>document.querySelector(".atlas-history-hud strong")?.textContent.startsWith(name+" · "),city.name);
   const count=await history.locator("[data-h=slider]").getAttribute("max");
   assert.ok(Number(count)>0);
 }
 await history.locator("[data-h=region]").selectOption("shanghai");
 await p.waitForFunction(()=>document.querySelector(".atlas-history-hud strong")?.textContent.startsWith("上海 · "));
 await history.locator("[data-h=stride]").selectOption("12");
 await history.locator("[data-h=speed]").selectOption("4");
 await history.locator("[data-h=line]").selectOption({index:1});
 await history.locator("[data-h=journal]").evaluate(n=>n.closest("details").open=true);
 await history.locator("[data-h=journal]").selectOption("上海");
 assert.ok(await history.locator("[data-h=dates] a").count()>0);
 await shots(p,"history-"+width);
 console.log("play",width,"six choices, canvas ink",picture,"4/9/12 stations, 5 daily answers, 8 snapshots, chronology");
 await p.waitForFunction(()=>navigator.serviceWorker.controller!==null,null,{timeout:30000});
 await p.close();
 await context.setOffline(true);
 const offline=await context.newPage();
 offline.on("pageerror",e=>errors.push(e.message));
 await offline.goto(url+"#rail-daily",{waitUntil:"domcontentloaded"});
 await offline.waitForFunction(()=>globalThis.RoamFeed?.complete,null,{timeout:10000});
 await offline.locator('[data-experience-page="rail-daily"] .dispatch-ticket').first().waitFor();
 assert.equal(await offline.evaluate(()=>atlasRailDirectory.trains.length),11569);
 await offline.locator('[data-experience="history"]').click();
 await offline.locator('[data-h=region]').selectOption("shanghai");
 await offline.waitForFunction(()=>document.querySelector(".atlas-history-hud strong")?.textContent.startsWith("上海 · "));
 console.log(width,"offline Shanghai history ready");
 console.log(width,"service worker, closed tab, reopened offline, full schedule and new challenge");
 assert.deepEqual(errors,[]);
 } finally {await context.close()}
}
(async()=>{const browser=await chromium.launch({headless:true,executablePath:process.env.RAILWAY_BROWSER});
 try{for (const w of [1440,390]) await exercise(browser,w)} finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
