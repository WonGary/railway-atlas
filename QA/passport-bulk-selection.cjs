// Usage: node QA/passport-bulk-selection.cjs /path/to/Web /path/to/new-result.json all
// Uses playwright-core and a local Chromium browser; RAILWAY_BROWSER can set its path.
const fs = require("node:fs"), path = require("node:path"), crypto = require("node:crypto");
const {isDeepStrictEqual: same} = require("node:util");
const {chromium} = require("playwright-core");
const [rootArg, output, suite="base"] = process.argv.slice(2), web = path.resolve(rootArg);
const host = "http://127.0.0.1:32761", storage = "railway-atlas-passport";
const mime = {".html":"text/html; charset=utf-8",".css":"text/css",".js":"text/javascript",".mjs":"text/javascript",".json":"application/json",".svg":"image/svg+xml",".png":"image/png"};
const sha = bytes => crypto.createHash("sha256").update(bytes).digest("hex");
const report = {started:new Date().toISOString(), suite, appSHA256:sha(fs.readFileSync(path.join(web,"app.js"))), results:[]};
const rides = ["T901","T902","T903","T904"].map((train,i) => ({
  id:`qa-bulk-${i+1}`, date:`2024-01-0${i+1}`, train, from:"甲站", to:"乙站", departure:"08:00",
  source:"manual", status:"needsReview", note:`测试备注${i}`, manualRouteChoices:{"甲/乙":`备选${i+1}`},
  ticket:{fare:i%2===0?"34.5":"",basis:i%2===0?"手工核对":"",seat:`00${i+1}A`,coach:"02",seatClass:"二等座",attribute:"全价票",passengerOwner:i===2?"非本人":"本人"}
}));
const archive = rows => ({name:"qa-passport.json",mimeType:"application/json",buffer:Buffer.from(JSON.stringify({version:1,journeys:rows}))});
const byTrain = rows => rows.map(r=>[r.train,r.status]);
const base = ["delete-before","manual-prepend","import-prepend","delete-selected","filtered-all","clear","invalid-fare","stale-tab"];
const extra = ["ledger-cards","ambiguous-ids","combined-edits","same-service"];
const cases = suite==="all"?[...base,...extra]:suite==="extra"?extra:base;
function zipNames(bytes) {
  const end=bytes.lastIndexOf(Buffer.from([0x50,0x4b,0x05,0x06]));
  if(end<0)throw Error("missing ZIP directory");
  const names=[], count=bytes.readUInt16LE(end+10); let offset=bytes.readUInt32LE(end+16);
  for(let i=0;i<count;i++){
    if(bytes.readUInt32LE(offset)!==0x02014b50)throw Error("bad ZIP entry");
    const n=bytes.readUInt16LE(offset+28), extra=bytes.readUInt16LE(offset+30), comment=bytes.readUInt16LE(offset+32);
    names.push(bytes.toString("utf8",offset+46,offset+46+n));offset+=46+n+extra+comment;
  }
  return names;
}
async function run(browser,width,scenario) {
  const ctx = await browser.newContext({viewport:{width,height:width===390?844:900},hasTouch:width===390,serviceWorkers:"block",acceptDownloads:true});
  const result={width,scenario,checks:[],errors:[]}; report.results.push(result);
  function verify(label,actual,expected) {
    const ok=same(actual,expected); result.checks.push({label,ok});
    if(!ok) result.errors.push({label,actual,expected});
  }
  try {
    await ctx.route("**/*", async r=>{
      const u=new URL(r.request().url()); if(u.origin!==host)return r.abort();
      const name=decodeURIComponent(u.pathname==="/"?"/index.html":u.pathname), f=path.resolve(web,"."+name);
      if(!f.startsWith(web+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile())return r.fulfill({status:404,body:""});
      return r.fulfill({body:fs.readFileSync(f),contentType:mime[path.extname(f)]||"application/octet-stream"});
    });
    const p=await ctx.newPage(); p.setDefaultTimeout(4000);
    const L=s=>p.locator(s), hit=loc=>width===390?loc.tap():loc.click();
    async function nav() {
      await p.waitForFunction(()=>Boolean(document.querySelector("#journeyForm")?.elements.date.value));
      if(!await L('[data-view="experiences"]').isVisible() || (width===390 && await L("#toggleWorkspace").getAttribute("aria-expanded")!=="true"))
        await hit(L("#toggleWorkspace"));
      await hit(L('button[data-view="experiences"]')); await hit(L('button[data-experience="passport"]'));
    }
    async function openGroup(selector) {
      if(!await L(selector).evaluate(d=>d.open)) await hit(L(selector+" > summary"));
    }
    async function load(rows,n) {
      await openGroup("#passportDataGroup"); await L("#importPassport").setInputFiles(archive(rows));
      await p.waitForFunction(n=>document.querySelectorAll("#passportList .journey-record").length===n,n);
    }
    async function exportBook() {
      await openGroup("#passportDataGroup");
      const [d]=await Promise.all([p.waitForEvent("download"),hit(L("#exportPassport"))]);
      if(d.suggestedFilename()!=="railway-atlas-passport.json")throw Error("unexpected download name");
      return JSON.parse(fs.readFileSync(await d.path(),"utf8")).journeys;
    }
    const row=train=>L("#passportList .journey-record").filter({has:p.getByRole("checkbox",{name:new RegExp(train+"$")})});
    const pick=t=>hit(row(t).locator(".passport-record-check"));
    const selected=()=>L("#passportList .passport-record-check:checked").evaluateAll(es=>es.map(e=>e.getAttribute("aria-label").split(" ").at(-1)));
    const seed=structuredClone(rides);
    if(scenario==="same-service")Object.assign(seed[2],{train:seed[1].train,date:seed[1].date});
    await p.goto(host,{waitUntil:"domcontentloaded"}); await nav(); await load(seed,4);
    const original=await exportBook(); verify("fixture IDs",original.map(r=>r.id),rides.map(r=>r.id));
    const external=[{...rides[0],id:"qa-prepend-extra",train:"T999",date:"2024-01-09"}];
    let expected=structuredClone(original), targets=["T902"], apply=true, expectedSelection=["T902"];
    const status=scenario==="combined-edits"?"cancelled":"travelled";
    if(scenario==="filtered-all"){
      await pick("T901"); await pick("T902"); await hit(L("#passportMissingFare"));
      verify("filter drops hidden selection",await selected(),["T902"]);
      await hit(L("#passportSelectAll")); targets=["T902","T904"];expectedSelection=targets;
      verify("only missing fares visible",await L("#passportList .journey-record").count(),2);
    } else if(scenario==="same-service") {
      await hit(row("T902").first().locator(".passport-record-check"));
      await hit(row("T901").locator(".remove-journey"));expected=expected.slice(1);
    } else if(scenario==="ambiguous-ids") {
      expected[0].id=expected[1].id.toUpperCase();delete expected[2].id;
      await p.evaluate(([k,rows])=>localStorage.setItem(k,JSON.stringify(rows)),[storage,expected]);
      await p.reload({waitUntil:"domcontentloaded"});await nav();
      verify("two colliding IDs and a missing ID cannot be selected",await L(".passport-record-check:disabled").count(),3);
      await hit(L("#passportMissingFare"));await hit(L("#passportSelectAll"));
      verify("hidden duplicate disqualifies the visible twin",await row("T902").locator("input").isDisabled(),true);
      verify("ambiguous rows explained",/编号缺失或重复/.test(await L("#appToast").textContent()),true);
      targets=["T904"];expectedSelection=targets;
    } else {
      await pick("T902");
      if(scenario==="delete-before"||scenario==="delete-selected"){
        const removed=scenario==="delete-selected"?"T902":"T901"; await hit(row(removed).locator(".remove-journey"));
        expected=expected.filter(r=>r.train!==removed);
        if(removed==="T902"){targets=[];expectedSelection=[];apply=false;}
      } else if(scenario==="manual-prepend"){
        await openGroup("#journeyFormGroup"); const f=L("#journeyForm");
        for(const [k,v] of Object.entries({date:"2024-01-09",train:"T999",from:"丙站",to:"丁站",note:"测试新增"})) await f.locator(`[name=${k}]`).fill(v);
        await hit(f.locator('button[type=submit]')); await row("T999").waitFor();
        const all=await exportBook();verify("inserted ahead, existing records unchanged",all.slice(1),original);expected=[all[0],...expected];
      } else if(scenario==="import-prepend"){
        await load(external,5); const all=await exportBook();verify("imported ahead, existing records unchanged",all.slice(1),original);expected=[all[0],...expected];
      } else if(scenario==="clear"){
        await hit(L("#passportSelectAll"));verify("all four selected",await selected(),rides.map(r=>r.train));
        await hit(L("#passportClearSelection"));targets=[];expectedSelection=[];apply=false;
      } else if(scenario==="invalid-fare"){
        await L("#passportBulkFare").fill("-1"); await hit(L("#passportApplyBulk"));
        verify("invalid fare rejected",await L("#passportBulkFare").evaluate(i=>!i.checkValidity()),true);
        verify("no row changed on invalid input",await exportBook(),expected);
        await L("#passportBulkFare").fill("");
      } else if(scenario==="ledger-cards"){
        await pick("T904");await hit(row("T901").locator(".remove-journey"));expected=expected.slice(1);
        targets=["T902","T904"];expectedSelection=targets;
        await hit(L("#passportLedgerOpen"));verify("ledger shows selected trains in order",
          (await L("#passportLedgerRows legend").allTextContents()).map(t=>t.match(/T\d+/)?.[0]),targets);
        await hit(L("#passportLedgerCancel"));
        await hit(L("#passportSaveCards"));await p.waitForFunction(()=>document.querySelector("#passportCardProgress").textContent==="已收藏 2 张。",null,{timeout:10000});
        const cards=await p.evaluate(()=>JSON.parse(localStorage.getItem("railway-atlas-postcard-collection")));
        verify("saved card identities and seats",cards.map(c=>[c.fields.postcardTrain,[c.fields.postcardSeat,c.fields.postcardSeatOther].includes(rides.find(r=>r.train===c.fields.postcardTrain)?.ticket.seat)]),targets.map(t=>[t,true]));
        const [zip]=await Promise.all([p.waitForEvent("download",{timeout:12000}),hit(L("#passportZipCards"))]);
        const names=zipNames(fs.readFileSync(await zip.path()));verify("actual ZIP contains only these two tickets",names.map(n=>n.match(/-(T\d+)-/)?.[1]),targets);
      } else if(scenario==="combined-edits"){
        await L("#passportBulkOwner").selectOption("非本人");await L("#passportBulkFare").fill("21.5");
      } else if(scenario==="stale-tab"){
        const tab=await ctx.newPage();await tab.goto(host,{waitUntil:"domcontentloaded"});
        await tab.evaluate(k=>{const rows=JSON.parse(localStorage.getItem(k));rows[2].note="另一窗口的合成修改";localStorage.setItem(k,JSON.stringify(rows));},storage);
        await tab.close();expected[2].note="另一窗口的合成修改";targets=[];
      }
    }
    verify("selected trains before applying",await selected(),expectedSelection);
    verify("bulk bar visibility",await L("#passportBulkBar").isVisible(),apply);
    if(apply){
      await L("#passportBulkStatus").selectOption(status);await hit(L("#passportApplyBulk"));
      if(scenario==="stale-tab")verify("stale write warned",/刷新/.test(await L("#appToast").textContent()),true);
    }
    if(scenario==="delete-selected"&&await L("#passportBulkBar").isVisible()){
      await L("#passportBulkStatus").selectOption("travelled");await hit(L("#passportApplyBulk"));
    }
    const ids=new Set(rides.filter(r=>targets.includes(r.train)).map(r=>r.id));
    expected=expected.map(r=>!ids.has(r.id)?r:scenario==="combined-edits"?
      {...r,status,ticket:{...r.ticket,passengerOwner:"非本人",fare:"21.5",fareSource:"手填"}}:{...r,status});
    await p.reload({waitUntil:"domcontentloaded"});await nav();
    const actual=await exportBook();result.expectedStatuses=byTrain(expected);result.exportedStatuses=byTrain(actual);
    verify("persisted states by ID",actual.map(r=>[r.id,r.status]),expected.map(r=>[r.id,r.status]));
    verify("all exported fields and row order",actual,expected);
    verify("no selection restored after reload",await selected(),[]);
  } catch(e) { result.errors.push({driver:e.message}); }
  finally {await ctx.close();result.passed=result.errors.length===0; console.log(width,scenario,result.passed?"PASS":"FAIL",result.errors.map(e=>e.label||e.driver).join("; "));}
}
(async()=>{
  if(fs.existsSync(output))throw Error("refusing to overwrite evidence: "+output);
  const macEdge="/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge";
  const browser=await chromium.launch({headless:true,executablePath:process.env.RAILWAY_BROWSER||(fs.existsSync(macEdge)?macEdge:undefined),args:["--no-proxy-server"]});
  report.browser=browser.version();
  try {await Promise.all([1400,390].map(async w=>{for(const c of cases)await run(browser,w,c);}));}
  finally {await browser.close();report.ended=new Date().toISOString();fs.writeFileSync(output,JSON.stringify(report,null,2)+"\n",{flag:"wx"});}
  if(report.results.some(r=>!r.passed))process.exitCode=1;
})().catch(e=>{console.error(e);process.exitCode=2;});
