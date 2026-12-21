const assert=require("node:assert/strict"),path=require("node:path");
const {withBrowser}=require("../Portable/check-history-network.cjs");
const key="railway-atlas-map-settings-v1";
withBrowser(async({browser,url})=>{
 for(const w of [1440,820,390,320]){
  const ctx=await browser.newContext({viewport:{width:w,height:900},hasTouch:w<1000,isMobile:w<1000,serviceWorkers:"block"});
  const p=await ctx.newPage(),errors=[];
  p.setDefaultTimeout(8000);p.on("pageerror",e=>errors.push(e.message));
  await p.route("**/*",r=>r.request().url().startsWith(url)?r.continue():r.abort());
  await p.addInitScript(k=>{if(!localStorage.getItem(k))localStorage.setItem(k,JSON.stringify({uiScale:.9,panelWidth:333}))},key);
  const show=async()=>{
    await p.waitForFunction(()=>typeof state!=="undefined" && state.map && state.routes.length && document.querySelector("#interfaceSizing"));
    await p.evaluate(()=>{setWorkspaceOpen(true);setWorkspaceView("settings")});
    await p.locator("#interfaceSizing").waitFor();
  };
  const metrics=()=>p.evaluate(()=>{
    const q=s=>document.querySelector(s),width=el=>el.getBoundingClientRect().width;
    const root=q('#interfaceSizing');
    const sample=q('.size-preview'),button=sample.querySelector('span');
    return {font:parseFloat(getComputedStyle(sample.querySelector('strong')).fontSize),pad:parseFloat(getComputedStyle(button).paddingTop),
      panel:width(q('.left-rail')),space:parseFloat(getComputedStyle(sample).paddingTop),overflow:root.scrollWidth-root.clientWidth,
      chosen:q('.size-actions output').value,prefs:AtlasPrefs.value.uiScale,base:AtlasPrefs.value.panelWidth,
      clip:[...q('.size-presets').children].some(b=>b.scrollWidth>b.clientWidth+1)};
  });
  await p.goto(url,{waitUntil:'domcontentloaded'});await show();
  const start=await metrics();assert.equal(start.prefs,.9);assert.equal(start.base,333);
  const presets=p.locator('.size-presets button');
  assert.deepEqual(await presets.allTextContents(),["超小","小","中","大","超大"]);
  const compact=p.locator(".size-compact");
  await compact.click();
  const custom=await metrics();
  assert.equal(custom.chosen,"预设 · 大字紧凑");
  assert.equal(custom.overflow,0);
  assert.deepEqual(await p.evaluate(()=>{
    const m=AtlasPrefs.value;
    return [m.fontScale,m.buttonScale,m.spacingScale,m.panelScale,m.satelliteLabelScale,m.assistantFontScale];
  }),[1.2,.8,.75,.95,1.25,1.3]);
  let prior=0;
  for(const i of [0,1,2,3,4]){
    await presets.nth(i).click();
    const m=await metrics();console.log(w,i,JSON.stringify(m));
    assert.ok(m.font>prior && !m.clip && m.overflow<3);
    assert.equal(m.base,333);prior=m.font;
  }
  await presets.nth(2).click();
  await p.locator(".size-fine > summary").click();
  async function set(k,v){await p.locator("#pref-"+k).evaluate((el,val)=>{el.value=val;el.dispatchEvent(new Event('input'));el.dispatchEvent(new Event('change'))},v)}
  const original=await metrics();
  await p.evaluate(()=>{window.modeChanges=0;window.addEventListener("atlas-network-mode",()=>window.modeChanges++)});
  const real=()=>p.locator(".workspace-tab.selected").first().evaluate(el=>[parseFloat(getComputedStyle(el).fontSize),parseFloat(getComputedStyle(el).paddingTop)]);
  const normalTab=await real();
  await set("fontScale",1.3);const text=await metrics();
  assert.ok(text.font>original.font && text.pad===original.pad && text.panel===original.panel);
  await set("buttonScale",.75);const buttons=await metrics();assert.ok(buttons.pad<text.pad&&buttons.font===text.font);
  const customTab=await real();
  assert.ok(customTab[0]>normalTab[0] && customTab[1]<normalTab[1],JSON.stringify({normalTab,customTab}));
  assert.equal(await p.evaluate(()=>window.modeChanges),0);
  await set("spacingScale",.8);const space=await metrics();assert.ok(space.space<buttons.space && space.pad===buttons.pad);
  await set("panelScale",1.2);const panel=await metrics();assert.ok(panel.panel>=space.panel&&panel.font===space.font);
  if(w===1440)assert.ok(panel.panel>space.panel);
  assert.equal(panel.chosen,"自定义");
  if(process.env.ATLAS_SCREEN_DIR)await p.locator('#interfaceSizing').screenshot({path:path.join(process.env.ATLAS_SCREEN_DIR,'web-'+w+'.png')});
  await p.reload({waitUntil:"domcontentloaded"});await show();
  assert.deepEqual(await metrics(),panel);
  await p.locator('.size-actions button').click();assert.deepEqual(await metrics(),original);
  for(const [overall,font,buttons,panel] of [[1.6,1.6,1.5,.75],[.75,1.6,.7,.75],[1.6,.75,1.5,1.5]]){
    for(const [k,v] of Object.entries({uiScale:overall,fontScale:font,buttonScale:buttons,panelScale:panel,spacingScale:1.5}))await set(k,v);
    const m=await metrics();console.log("extreme",w,overall,font,buttons,m.overflow,m.clip);
    assert.ok(!m.clip && m.overflow<3);
    await p.locator(".size-actions button").click();
    assert.deepEqual(await metrics(),original);
  }
  await compact.click();
  if(process.env.ATLAS_SCREEN_DIR && w===1440)await p.locator('#interfaceSizing').screenshot({path:path.join(process.env.ATLAS_SCREEN_DIR,'compact.png')});
  await p.evaluate(()=>{
    document.querySelector("#assistantPanel").hidden=false;
    document.querySelector("#assistantConfig").open=false;
    const log=document.querySelector("#conversation");
    log.replaceChildren();
    addMessage("user","从成都西去广元，下一站是哪一站？");
    addMessage("assistant","下一站是广元。\n\n**乘车提示**  请提前准备。\n\n|车次|出发|\n|---|---|\n|V546|08:16|");
    const live=document.createElement("div");
    live.className="assistant-stream";live.textContent="下一站是广元。";log.append(live);
  });
  const pop=await ctx.newPage();pop.setDefaultTimeout(8000);
  await pop.goto(url+"?assistant=1",{waitUntil:"domcontentloaded"});
  const point=(page,selector)=>page.locator(selector).first().evaluate(el=>parseFloat(getComputedStyle(el).fontSize));
  const snapshot=async()=>Promise.all([".message.user .message-body",".message.assistant .message-body",".assistant-stream","#questionInput"].map(s=>point(p,s)));
  for(const scale of [1.3,1,2,.75,1.3]) {
    await set("assistantFontScale",scale);
    await pop.waitForFunction(n=>Math.abs(parseFloat(getComputedStyle(document.querySelector("#questionInput")).fontSize)-n)<.01,13*scale);
    const fonts=await snapshot();
    assert.ok(fonts.every(v=>Math.abs(v-13*scale)<.01),JSON.stringify(fonts));
    assert.equal((await metrics()).font,custom.font);
    assert.equal(await p.evaluate(()=>AtlasPrefs.value.satelliteLabelScale),1.25);
    if(w===1440 && process.env.ATLAS_SCREEN_DIR && [1,1.3].includes(scale))
      await p.locator('#conversation').screenshot({path:path.join(process.env.ATLAS_SCREEN_DIR,'conversation-'+scale+'.png')});
  }
  await pop.close();
  await p.evaluate(()=>document.querySelector(".message.assistant button").click());
  assert.ok(Math.abs(await point(p,"#replyReaderBody")-20.8)<.01);
  await p.evaluate(()=>document.querySelector("#replyReader").close());
  await set("satelliteLabelScale",1.8);
  assert.ok((await snapshot()).every(v=>Math.abs(v-16.9)<.01));
  await p.reload({waitUntil:"domcontentloaded"});await show();
  assert.deepEqual(await p.evaluate(()=>[AtlasPrefs.value.satelliteLabelScale,AtlasPrefs.value.assistantFontScale]),[1.8,1.3]);
  console.log("PASS",w,"compact, independent labels, questions, live and rich replies, reader, second window, reload");
  assert.deepEqual(errors,[]);await ctx.close();
 }
 console.log('PASS presets, independent settings, legacy config, restart, restore and viewport containment');
}).catch(e=>{console.error(e);process.exitCode=1})
