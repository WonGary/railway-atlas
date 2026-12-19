// Serve real package members through Playwright. Inject a single fault only in the selected line's overview.
const fs=require("node:fs"),path=require("node:path"),{createHash}=require("node:crypto");
const {chromium}=require("playwright-core"),JSZip=require("jszip");
const [source,receipt,mode="check"]=process.argv.slice(2);
const origin="http://127.0.0.1:32750";
const samples=[
  ["抚远","前抚线",5,5,"disconnect"],["镜铁山","嘉镜线",3,4,"truncated"],
  ["延庆","延庆线",1,1,"503"],["红果","水红线",16,18,"disconnect"],
  ["韶山","韶山线",1,1,"truncated"],["新青","南乌线",13,13,"503"]
];
const mime={".js":"text/javascript",".mjs":"text/javascript",".json":"application/json",".html":"text/html; charset=utf-8",".css":"text/css",".svg":"image/svg+xml",".png":"image/png",".wasm":"application/wasm"};
const sha=b=>createHash("sha256").update(b).digest("hex");
const audit={start:new Date().toISOString(),mode,results:[]};
const knownGaps={"嘉镜线":["嘉峪关—绿化"],"水红线":["曹家湾—六盘水南","六盘水南—玉舍"]};
async function run(){
  if(fs.existsSync(receipt))throw Error("请选择新的回执路径");
  const isZip=fs.statSync(source).isFile();
  const bytes=isZip?fs.readFileSync(source):null;
  const zip=isZip?await JSZip.loadAsync(bytes):null;
  audit.packageSHA256=isZip?sha(bytes):null;
  async function read(name){
    if(zip)return zip.file("Web/"+name)?.async("nodebuffer");
    const file=path.resolve(source,name);
    return file.startsWith(path.resolve(source)+path.sep)&&fs.statSync(file,{throwIfNoEntry:false})?.isFile()?fs.readFileSync(file):null;
  }
  audit.rendererSHA256=sha(await read("line-focus.js"));
  const index=JSON.parse(await read("station-directory/overviews/index.json"));
  const browser=await chromium.launch({executablePath:process.env.RAILWAY_BROWSER||"/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
    headless:true,args:["--disable-sync","--no-proxy-server","--host-resolver-rules=MAP * ~NOTFOUND"]});
  try{
    audit.browser=browser.version();
    for(const width of (mode==="baseline"?[1440]:[1440,390])){
      for(const [station,title,sections,total,fault] of samples){
        const row={width,station,title,fault,requests:0,expected:[sections,total]};
        audit.results.push(row);
        const ctx=await browser.newContext({locale:"zh-CN",viewport:{width,height:width===390?844:900},serviceWorkers:"block"});
        try{
          const target="station-directory/overviews/"+index.files[title];
          await ctx.route("**/*",async route=>{
            const url=new URL(route.request().url());
            if(url.origin!==origin)return route.abort();
            const key=decodeURIComponent(url.pathname.slice(1))||"index.html";
            if(key===target && ++row.requests===1){
              if(fault==="disconnect")return route.abort("connectionreset");
              if(fault==="truncated")return route.fulfill({status:200,contentType:"application/json",body:'{"broken":'});
              return route.fulfill({status:503,body:""});
            }
            const body=await read(key);
            return body?route.fulfill({body,contentType:mime[path.extname(key)]||"application/octet-stream"}):route.fulfill({status:404,body:""});
          });
          const p=await ctx.newPage();p.setDefaultTimeout(5500);
          await p.goto(origin,{waitUntil:"domcontentloaded"});
          await p.waitForFunction(()=>typeof state!=="undefined" && !!state.map?.getPane("lineFocus"));
          const ws=p.locator("#toggleWorkspace");if(await ws.getAttribute("aria-expanded")!=="true")await ws.click();
          await p.locator("button[data-view=stations]").click();await p.locator("#stationSearch").fill(station);
          await p.locator(`#directoryList [data-station="${station}"]`).click();
          const group=p.locator("#infoContent [data-directory-group=lines]");
          if(!await group.evaluate(el=>el.open))await group.locator(":scope > summary").click();
          const line=group.locator("summary").filter({hasText:new RegExp("^"+title+"\\s*·")});
          await line.evaluate(el=>el.addEventListener("pointerdown",()=>window.__railClick=performance.now(),{once:true}));
          await line.click();
          await p.waitForFunction(name=>LineFocus.active?.title===name&&!!LineFocus.active.work,title);
          await p.evaluate(()=>Promise.race([LineFocus.active.work,new Promise(resolve=>setTimeout(resolve,4500))]));
          Object.assign(row,await p.evaluate(()=>({elapsedMs:Math.round(performance.now()-window.__railClick),
            status:document.getElementById("lineFocusNote").textContent,overview:LineFocus.active.overview,
            drawnPaths:LineFocus.active.parts?.length||0})));
          if(mode!=="baseline" && knownGaps[title]){
            const detail=p.locator("#lineGapList");
            await detail.locator("summary").click();row.gaps=await detail.locator("li").allInnerTexts();
            if(JSON.stringify(row.gaps)!==JSON.stringify(knownGaps[title]))throw Error("待查区间名称与顺序不符");
          }
          row.availableInTime=row.overview?.sections===sections && row.overview?.totalSections===total && row.drawnPaths>0 && row.elapsedMs<5000;
          row.recovered=row.requests===2 && row.availableInTime;
        }catch(error){row.error=error.message.slice(0,400);}
        finally{await ctx.close();}
      }
    }
  }finally{await browser.close();audit.end=new Date().toISOString();fs.writeFileSync(receipt,JSON.stringify(audit,null,2)+"\n",{flag:"wx"});}
  const passed=audit.results.filter(r=>r.recovered).length;
  console.log(`${audit.results.filter(r=>r.availableInTime).length}/${audit.results.length} 例在五秒内显示已有区间数，其中 ${passed} 例重新读到线路分片`);
  if(mode!=="baseline" && passed!==audit.results.length)process.exitCode=1;
}
run().catch(err=>{console.error(err);process.exitCode=1;});
