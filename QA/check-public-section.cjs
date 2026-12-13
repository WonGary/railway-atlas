const assert=require("node:assert/strict");
const {withBrowser}=require("../Portable/check-history-network.cjs");
withBrowser(async({browser,url})=>{
  const ctx=await browser.newContext({serviceWorkers:"block",viewport:{width:400,height:820}});
  await ctx.route("**/*",r=>new URL(r.request().url()).origin===new URL(url).origin?r.continue():r.abort());
  try {
    const page=await ctx.newPage();
    await page.goto(url,{waitUntil:"domcontentloaded"});
    await page.waitForFunction(()=>typeof JourneyKeepsakes!=="undefined" && typeof RailPaths!=="undefined");
    const rows=await page.evaluate(async()=>{
      const q={train:"D174",date:"2026-11-26",from:"陇南",to:"广元",departure:"13:22",boarding:true};
      const original=await RailPaths.find(q), result=[];
      for(const train of ["D174","D174/SELFTEST","D174/D175","D175"]) {
        const link=await JourneyKeepsakes.verifiedRideURL({...original,train,note:"SECRET",seat:"017a",ticket:"F000001"});
        result.push(link);
      }
      let rejected=false;
      const bad=structuredClone(original);bad.stops[0].departure++;
      try{await JourneyKeepsakes.verifiedRideURL(bad);}catch{rejected=true;}
      if(!rejected)throw Error("private time accepted");
      return result;
    });
    for(const [i,num] of ["D174","D174","D174/D175","D175"].entries()){
      const hash=new URLSearchParams(new URL(rows[i]).hash.slice(1));
      assert.deepEqual(Object.fromEntries(hash),{ride:"1",train:num,day:"2026-11-26",from:"陇南",to:"广元",depart:"13:22",trip:"880000D17403"});
    }
    assert.equal(rows[0],rows[1]);
    const friend=await ctx.newPage();
    await friend.goto(url+new URL(rows[1]).hash,{waitUntil:"domcontentloaded"});
    await friend.waitForFunction(()=>state.route?.stops.map(s=>s.name).join("/")==="陇南/广元");
    console.log("PASS 4 份七字段链接、私有后缀等价、冲突拒绝、实际接收页面恢复陇南→广元");
    const legacy=await ctx.newPage();
    await legacy.goto(url+new URL(rows[0]).hash.replace("train=D174","train=D174%2FSELFTEST"),{waitUntil:"domcontentloaded"});
    await legacy.waitForFunction(()=>state.route?.train==="D174" && !location.hash.includes("SELFTEST"));
    assert.equal(await legacy.locator("body").innerText().then(s=>s.includes("SELFTEST")),false);
    console.log("PASS 旧链接进入后清理地址栏与界面车次");
    await page.evaluate(async()=>{cardRoute=await RailPaths.find({train:"D174/SELFTEST",date:"2026-11-26",from:"陇南",to:"广元",boarding:true});document.getElementById("createRideShare").click();});
    await page.waitForFunction(()=>document.getElementById("rideShareResult").hidden===false);
    const payload=await page.evaluate(async()=>{
      let captured;Object.defineProperty(navigator,"share",{configurable:true,value:async x=>{captured=x;}});
      document.getElementById("systemRideShare").click();return captured;
    });
    assert.equal(payload.url,rows[0]);assert.deepEqual(Object.keys(payload).sort(),["title","url"]);
    console.log("PASS 分享按钮只交出固定标题和公开链接；未向社交平台发帖");
  } finally {await ctx.close();}
}).catch(e=>{console.error(e);process.exitCode=1;});
