const {chromium}=require("playwright-core");
const {pathToFileURL}=require("node:url"),path=require("node:path"),fs=require("node:fs"),assert=require("node:assert/strict");
const source=process.argv[2],shots=process.argv[3];
const edge="/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge";
(async()=>{
 const b=await chromium.launch({executablePath:fs.existsSync(edge)?edge:undefined});
 try{
  for(const [width,height] of [[1370,880],[390,844],[340,700]]){
   const context=await b.newContext({viewport:{width,height},offline:true,locale:'zh-CN',deviceScaleFactor:1,hasTouch:width<700,isMobile:width<700});
   const page=await context.newPage();page.setDefaultTimeout(5000);
   const errors=[],requests=[];
   page.on("pageerror",e=>errors.push(e.name+':'+e.message.slice(0,110)));
   page.on("request",r=>{if(/^https?:/.test(r.url()))requests.push(new URL(r.url()).hostname)});
   const txt=id=>page.locator('#'+id).innerText();
   const shot=async id=>{if(shots)await page.screenshot({path:path.join(shots,id+"-"+width+".png")})};
   const fit=()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth &&
     ['.trip','.deck','.transport','#stage','#viewport'].every(key=>{const e=document.querySelector(key);return e.scrollWidth<=e.clientWidth+1}));
   async function pick(no,cc){
     await page.locator('#choose').click();await page.locator('#country').selectOption(cc);
     await page.locator('#filter').fill(no);
     await page.locator('[data-train="'+no+'"]').click();
   }
   await page.goto(pathToFileURL(path.resolve(source)).href,{waitUntil:'load'});
   await page.waitForTimeout(200);await shot("initial");assert.deepEqual(errors,[]);
   assert.equal(await txt("number"),'001Х');
   assert.equal(await txt("start"),'开始旅行');
   const map=page.locator('#map');
   const point=await map.evaluate(el=>{
     const c=el.getContext('2d'),{data}=c.getImageData(0,0,el.width,el.height);
     let sx=0,sy=0,n=0;
     for(let i=0;i<data.length;i+=4)if(data[i]===212&&data[i+1]===83&&data[i+2]===35){
       sx+=(i/4)%el.width;sy+=Math.floor(i/4/el.width);n++;
     }
     if(!n)throw Error("marker not found");
     return {x:sx/n,y:sy/n};
   });
   await map.click({position:point});
   assert.equal(await txt('boardName'),'阿拉木图2站');
   assert(await page.locator('[data-board-train="001Х"]').count());
   assert.equal(await page.locator('#boardDate').inputValue(),'2026-12-26');
   await page.locator('[data-board-train="003Т"]').click();
   assert.equal(await txt('number'),'003Т');assert.match(await txt('endpoint'),/阿斯塔纳/);
   await pick('001Х','kz');
   assert.equal(await page.locator("#stops .call").count(),9);
   assert.equal(await txt("dep"),'12/26 18:45 开');assert.equal(await txt("arr"),'12/27 12:58 到');
   assert(await fit());
   await page.locator('#reverse').click();
   assert.equal(await txt('number'),'001Ь');
   assert.equal(await txt("dep"),"12/27 14:41 开");
   assert.equal(await txt("arr"),"12/28 09:25 到");
   await page.locator('#reverse').click();
   assert.equal(await txt("dep"),"12/28 18:45 开");
   await page.locator('#date').selectOption({label:'2026-12-29'});
   assert(!await page.locator('#reverse').isDisabled());
   await page.locator('#date').selectOption({label:'2026-12-31'});
   assert.equal(await txt("dep"),"12/31 18:45 开");assert.equal(await txt("arr"),"01/01 12:58 到");
   await page.locator('#date').selectOption({label:'2027-01-04'});
   assert(await page.locator('#reverse').isDisabled());
   await page.locator('#date').selectOption({label:'2026-12-26'});
   await page.locator('#start').click();await page.waitForTimeout(730);await page.locator('#start').click();
   const elapsed=+await page.locator('#seek').inputValue();assert(elapsed>0);
   await page.locator('#chase').click();assert.equal(await page.locator('#follow').getAttribute('aria-pressed'),'true');
   await page.locator('#next').click();assert.equal(await txt('clock'),'23:11');
   await page.locator('#back').click();assert.equal(await txt('clock'),'18:45');
   await page.locator('#fit').click();await page.locator('#zoomIn').click();await page.locator('#zoomOut').click();
   await page.locator('#origin').selectOption('5');assert.equal(await txt("dep"),'12/27 06:30 开');
   assert.equal(await txt('duration'),'用时 6 小时 28 分');
   await page.locator('#destination').selectOption("7");assert.equal(await txt('arr'),'12/27 10:03 到');
   await page.locator('#date').selectOption({label:'2026-12-28'});assert.equal(await txt("dep"),'12/28 06:30 开');
   await page.locator('#destination').selectOption("8");
   await page.locator('#reverse').click();assert.equal(await txt("number"),"001Ь");assert.match(await txt('endpoint'),/塔什干北站 → 奇姆肯特/);
   assert.equal(await txt("dep"),"12/28 14:41 开");
   await page.locator('#choose').click();assert.equal(await page.locator("#results .option").count(),31);
   await shot('routes');await page.locator('#stationMode').click();
   assert.equal(await page.locator('.station-option').count(),107);
   await page.locator('#country').selectOption('kz');assert.equal(await page.locator('.station-option').count(),44);
   await page.locator('#filter').fill('Shymkent');await page.locator('[data-stop=SYM]').click();
   assert.equal(await txt('boardName'),'奇姆肯特');
   await page.locator('#boardDate').selectOption('2026-12-27');await shot('transfer');
   await page.locator('[data-board-train="001Х"]').click();
   assert.equal(await txt("dep"),"12/27 06:30 开");
   assert.equal(await txt('duration'),'用时 6 小时 28 分');
   for(const [no,cc,n] of [['317Щ','kg',43],['329Щ','tj',12],['722Б','by',5],['755А','ru',5],['762Ж','uz',4],['004Т','kz',4]]){
     await pick(no,cc);assert.equal(await page.locator("#stops .call").count(),n);
     if(no==='317Щ'){
       assert.match(await txt("duration"),/75 小时 56 分/);
       assert.match(await txt("arr"),/12\/29 22:08 到 UTC\+3/);
       await page.locator('#seek').evaluate(e=>{e.value=String(+e.max*.42);e.dispatchEvent(new Event('input',{bubbles:true}))});
       await page.evaluate(()=>scrollTo(0,0));await shot('across');
       await page.locator('#origin').selectOption('25');assert.equal(await txt('dep'),'12/28 18:04 开');
       assert.match(await txt("zone"),/UTC\+3/);
     }
     if(no==='329Щ')assert.match(await txt("caution"),/伏尔加斯基/);
     assert(await fit(),no+" "+width);
   }
   await page.locator('#guide').click();await page.locator('#manual .dismiss').click();
   await pick('001Х','kz');
   await page.locator('#seek').evaluate(e=>{e.value=String(+e.max*.68);e.dispatchEvent(new Event('input',{bubbles:true}))});
   await page.evaluate(()=>scrollTo(0,0));await shot('journey');
   await page.locator('#stops [data-station="SAR"]').click();assert.equal(await txt('clock'),'10:03');
   assert.match(await txt('movement'),/停站中/);
   await page.locator('#next').click();assert.equal(await txt("clock"),'12:58');
   assert.match(await txt("movement"),/已到达/);
   if(width===1370){
     const rows=await page.evaluate(()=>{
       const out=[];
       const catalog=JSON.parse(document.getElementById('data').textContent);
       document.getElementById('choose').click();
       const trains=Array.from(document.querySelectorAll('.option[data-train]')).map(v=>v.dataset.train);
       for(const no of trains){
         if(!document.getElementById('finder').open)document.getElementById('choose').click();
         document.querySelector('.option[data-train="'+no+'"]').click();
         for(const opt of Array.from(document.getElementById('date').options)){
            const date=document.getElementById('date');
            date.value=opt.value;date.dispatchEvent(new Event('change'));
            const trip=catalog.trips.find(r=>r.day===opt.value&&r.train===no);
            const summary=Array.from(document.querySelectorAll('.call')).map(e=>e.dataset.station);
            if(summary.join(',')!==trip.calls.map(v=>v[0]).join(','))throw Error('wrong stop sequence '+no);
            if(+document.getElementById('seek').max!==(trip.calls.at(-1)[1]-trip.calls[0][2])*60)throw Error('wrong duration '+no);
            out.push(no+'-'+opt.value);
         }
       }
       return out;
     });
     assert.equal(new Set(rows).size,97);
     console.log("PASS selected 31 train numbers and all 97 scheduled instances through the rendered controls");
   }
   assert.deepEqual(requests,[]);assert.deepEqual(errors,[]);
   console.log('PASS',width,height,'offline status, all 6 countries, date, direction, stop, range, seek, pause, arrival, no external requests');
   await context.close();
  }
 }finally{await b.close()}
})().catch(e=>{console.error(e.name,e.message.split('\n').slice(0,6).join(' ').slice(0,240),e.stack?.split('\n').find(l=>l.includes("check-page.cjs:"))?.split('check-page.cjs:').pop());process.exitCode=1});
