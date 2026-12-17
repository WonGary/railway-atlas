const {chromium}=require("playwright-core"),assert=require("node:assert/strict");
(async()=>{
const browser=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER});
try {
 for (const width of [390,1360]){
 const page=await browser.newPage({viewport:{width,height:760},serviceWorkers:"block"});
 await page.route(/^https:/,r=>r.abort());
 await page.goto(process.argv[2]+"?assistant=1",{waitUntil:"domcontentloaded"});
 await page.evaluate(()=>{
   window.askAssistant=async(q,s,p)=>new Promise(resolve=>{
     window.mock={append:text=>p.append(text),finish:()=>resolve({text:p.partial,citations:[]})};
   });
   document.querySelector("#questionInput").value="测试跟随";
   document.querySelector("#assistantForm").requestSubmit();
 });
 await page.waitForFunction(()=>!!window.mock,null,{timeout:3000});
 const more=async()=>{await page.evaluate(()=>mock.append("站名 | 时刻\n---|---\n杭州 | 08:34\n苏州 | 09:56\n\n".repeat(18)));await page.waitForTimeout(260)};
 const position=()=>page.evaluate(()=>{const e=document.querySelector("#conversation");return [e.scrollTop,e.scrollHeight-e.scrollTop-e.clientHeight]});
 await more(); assert.ok((await position())[1]<3);
 await more(); assert.ok((await position())[1]<3);
 const log=page.locator("#conversation");
 await log.hover();await page.mouse.wheel(0,-420);await page.waitForTimeout(240);
 const [top,gap]=await position();assert.ok(gap>100);
 await more();assert.ok(Math.abs((await position())[0]-top)<3);
 await page.click("#replyFollow");await more();assert.ok((await position())[1]<3);
 await log.evaluate(el=>el.scrollTop=100);await page.waitForTimeout(130);
 await page.evaluate(()=>mock.finish());await page.waitForTimeout(260);
 assert.ok(Math.abs((await position())[0]-100)<3);
 await page.click("#replyFollow");await page.waitForTimeout(100);assert.ok((await position())[1]<3);
 console.log(width,"follow, pause, resume, final tables passed");await page.close();
 }
} finally {await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
