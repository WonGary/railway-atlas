// Offline fixtures only. Exercise the actual Web CSV importer and export code.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
const read = p => readFile(new URL('../'+p,import.meta.url),'utf8');
const ext='BrowserExtensions/12306-points/';
const manifest=JSON.parse(await read(ext+'manifest.json'));
assert.deepEqual(manifest.permissions,['activeTab','scripting']);assert(!manifest.host_permissions && !manifest.content_scripts);
const ctx=vm.createContext({});vm.runInContext(await read(ext+'ledger.js'),ctx);
const L=ctx.RailwayPassportPoints;
const base={day:'2025-01-02',train:'G123',from:'甲东',to:'乙南',type:'乘车积分',
  kind:'二等座',coach:'03',attr:'全价票',rawPoints:'125',partCount:1,partIndex:0,ownerMark:'本人',seat:'017a'};
const counts=[];
const tabctx=vm.createContext({URL,chrome:{action:{onClicked:{addListener(fn){tabctx.run=fn;}},
  async setBadgeText(){},async setTitle(){}},scripting:{async executeScript(a){counts.push(a);}}}});
vm.runInContext(await read(ext+'background.js'),tabctx);
for(const url of ['https://example.invalid/tlcx/jfinformation.html','https://cx.12306.cn.example.invalid/tlcx/jfinformation.html',
  'https://cx.12306.cn/tlcx/memberApp.html','http://cx.12306.cn/tlcx/jfinformation.html']) await tabctx.run({id:1,url});
assert.equal(counts.length,0);await tabctx.run({id:2,url:'https://cx.12306.cn/tlcx/jfinformation.html'});
assert.equal(counts.length,1);assert.deepEqual(Array.from(counts[0].files),['ledger.js','panel.js']);
const panel=await read(ext+'panel.js');
assert(!/\b(?:fetch|XMLHttpRequest|sendBeacon|WebSocket|localStorage|indexedDB)\b|document\.cookie/u.test(panel));
assert.equal((panel.match(/\b(?:[a-zA-Z_$]+)\.click\(\)/gu)||[]).sort().join(','),'a.click(),old.click()');
assert.equal(L.fare(base).amount,'');assert.equal(L.fare(base,true).amount,'12.5');
assert.equal(L.fare({...base,attr:'学生票'},true).amount,'25.0');
assert.equal(L.fare({...base,partCount:2},true).amount,'');
assert.equal(L.fare({...base,type:'兑换车票',rawPoints:-2350}).amount,'23.5');
assert.equal(L.fare({...base,manual:'0'}).amount,'0.0');assert.equal(L.seatInfo('3下铺','硬卧').code,'0031');
const sleeper={...base,train:'K12',seat:'3下铺',kind:'硬卧',manual:'86.5',note:'有"引号",有逗号\n有换行'};
const emptySeat={...base,train:'G125',seat:'',note:''};
const input=[base,sleeper,emptySeat,{...base,ownerMark:'非本人',decision:'保留'},
  {...base,ownerMark:'待核对'},{...base,decision:'排除'},{...base,to:''},{...base,decision:'待核对'},
  {...base,type:'兑换车票'},{...base,type:'积分过期',decision:'保留'}];
const text=L.passportCSV(input,true);
const app=await read('Web/app.js'),start=app.indexOf('function parseCSV('),end=app.indexOf('\nlet cardRequest',start);
assert(start>0&&end>start);
const saved=vm.createContext({state:{journeys:[]},JourneyKeepsakes:{idFor:r=>[r.date,r.train,r.from,r.to,r.departure].join('|')},
  STORAGE:{passport:'test'},confirm:()=>true,TextDecoder,Uint8Array,writeStored:()=>true,renderPassport:()=>{},showToast:()=>{}});
vm.runInContext(await read('Web/library.js'),saved);
Object.assign(saved,{Blob,TextEncoder,localStorage:{getItem:()=>JSON.stringify(saved.state.journeys)}});
vm.runInContext(app.slice(app.indexOf("function storedPassportForEdit("),app.indexOf("function openPassportFare(")),saved);
vm.runInContext(app.slice(start,end)+';this.parse=parseCSV;this.ingest=importPassportFile;',saved);
const rows=saved.parse(text);assert.equal(rows.length,3);assert.equal(rows[0]['席位编码'],'017a');
assert.equal(rows[1]['席位编码'],'0031');assert.equal(rows[1]['票价（元）'],'86.5');assert.equal(rows[2]['座位号'],'');
assert(rows.every(r=>r.status==='needsReview'));assert(rows[1].note.includes(sleeper.note));
assert(rows[0].note.includes('017a')&&rows[0].note.includes('12.5 元'));
const f={target:{value:'fixture',files:[{name:'synthetic.csv',size:text.length,text:async()=>'\uFEFF'+text}]}};
await saved.ingest(f);await saved.ingest(f);assert.equal(saved.state.journeys.length,3);
assert.equal(saved.state.journeys[0].note,rows[0].note);
assert.equal(saved.state.journeys[0].ticket.seat,'017a');
assert.equal(saved.state.journeys[1].ticket.fare,'86.5');
assert.equal(saved.state.journeys[1].ticket.basis,rows[1]['计价依据']);
const sources=[...input,{...base,train:"D99",decision:"保留",type:"积分兑换车票",rawPoints:-1000},
  {...base,train:"G901",decision:"保留",adjustment:true},
  {...base,train:"D7",seat:"17A",manual:"0"},{...base,train:"D8",seat:"17a",rawPoints:"",manual:""}];
const raw=L.csv(sources,true), passports=L.passportCSV(sources,true);
const rawFile=(name,text)=>({target:{files:[{name,size:text.length,text:async()=>text}]}});
const fixtures=[["ledger.csv",raw],["passport.csv",passports]];
if(process.env.ATLAS_PREVIOUS_LEDGER) {
  const prev=vm.createContext({});vm.runInContext(await readFile(process.env.ATLAS_PREVIOUS_LEDGER,"utf8"),prev);
  const old=prev.RailwayPassportPoints || Object.values(prev).find(v=>v?.csv&&v?.candidate);
  fixtures.push(["older-ledger.csv",old.csv(sources)],["older-candidates.csv",old.csv(sources.filter(old.candidate))]);
}
for(const [name,source] of fixtures){
  saved.state.journeys=[];
  await saved.ingest(rawFile("source.csv",source));
  assert.deepEqual(Array.from(saved.state.journeys.filter(saved.personalPassenger),r=>r.train),["G123","K12","G125","D99","D7","D8"]);
  assert.deepEqual(Array.from(saved.state.journeys.filter(r=>!saved.personalPassenger(r)),saved.passengerOf),name.endsWith("ledger.csv")?["非本人","待核对"]:[]);
  const count=saved.state.journeys.length;
  await saved.ingest(rawFile("source.csv",source)); assert.equal(saved.state.journeys.length,count);
  assert.deepEqual(Array.from(saved.state.journeys.slice(-2),r=>[r.ticket.seat,r.ticket.fare]),[["17A","0.0"],["17a",""]]);
}
if(process.env.ATLAS_POINTS_FIXTURES) {
  const {writeFile}=await import("node:fs/promises"),{join}=await import("node:path");
  for(const [name,value] of fixtures) await writeFile(join(process.env.ATLAS_POINTS_FIXTURES,name),value);
}
for(const bad of ['date,from,to\n2026-01-01,A,",x','date,from,to\n2026-01-01,"A"xx,B','date,from,to\n2026-01-01,A"x,B',
  'date,from,to\n2026-01-01,A,B,C','date,from,发站,to\n2026-01-01,A,B,C']) assert.throws(()=>saved.parse(bad));
saved.state.journeys=[];
await saved.ingest(rawFile("conflict.csv","date,from,to,train,seat\n2026-01-01,A,B,G1,17a\n2026-01-01,A,B,G1,17A"));
assert.equal(saved.state.journeys.length,0);
const tsv='date\tfrom\tto\ttrain\n2026-01-01\t甲东\t乙西\tD1';
await saved.ingest({target:{files:[{name:'excel.tsv',size:tsv.length*2+2,arrayBuffer:async()=>new Uint8Array(Buffer.from('\uFEFF'+tsv,'utf16le')).buffer}]}});
assert.equal(saved.state.journeys[0].from,"甲东");
saved.confirm=()=>false;const before=JSON.stringify(saved.state.journeys);
await saved.ingest(rawFile("source.csv",raw));assert.equal(JSON.stringify(saved.state.journeys),before);
saved.confirm=()=>true;
await saved.ingest(rawFile("bad.csv","date,from,to,train\n2026-02-31,甲,乙,D7\n2026-03-01,甲,甲,D2"));
assert.equal(JSON.stringify(saved.state.journeys),before);
saved.state.journeys=[{id:'kept',date:'2025-01-02',train:'K12',from:'甲东',to:'乙南',departure:'10:35',status:'travelled',note:'保留'}];
const chinese={target:{files:[{name:'fixture.csv',size:80,text:async()=>'乘车日期,车次,发站,到站,席别,座位号,票价（元）,计价依据\n2025/1/2,K12,甲东,乙南,硬卧,3下铺,0,票面'}]}};
saved.confirm=()=>false;await saved.ingest(chinese);assert(!saved.state.journeys[0].ticket);
saved.confirm=()=>true;await saved.ingest(chinese);assert.equal(saved.state.journeys.length,1);
assert.equal(saved.state.journeys[0].id,'kept');assert.equal(saved.state.journeys[0].status,'travelled');
assert.equal(saved.state.journeys[0].ticket.fare,'0');assert.equal(saved.state.journeys[0].ticket.seat,'3下铺');
const [ride]=saved.state.journeys;saved.state.journeys=[];
await saved.ingest({target:{files:[{name:'backup.json',size:100,text:async()=>JSON.stringify({version:1,journeys:[ride]})}]}});
assert.equal(saved.state.journeys[0].ticket.basis,'票面');
vm.runInContext(app.slice(app.indexOf('function csvEscape('),app.indexOf('function exportPassportCSV(')),saved);
const roundtrip=saved.parse(vm.runInContext('passportCSVLines(state.journeys).join("\\r\\n")',saved));
assert.equal(roundtrip[0]['座位号'],'3下铺');assert.equal(roundtrip[0]['票价（元）'],'0');
const other={...base,seat:'',ownerMatch:'本人',ownerMark:''};assert.equal(L.merge([other],L.csv([base])).rows,1);assert.equal(other.seat,'017a');
const transaction=[{...base,ownerMark:"本人",seat:"017B"},{...base,type:"兑换车票",ownerMark:"非本人",seat:"017a",decision:"保留"},
  {...base,ownerMark:"待核对",seat:"018A"}];
const fullLedger=L.csv(transaction);
assert.equal(saved.parse(L.passportCSV(transaction)).length,1);
assert.equal(saved.parse(L.passportCSV(transaction))[0]["乘车人归属"],"本人");
saved.state.journeys=[];saved.confirm=message=>{assert.match(message,/新增 3 条记录，给 0 条/);return true;};
const allFile={target:{files:[{name:"all.csv",size:800,text:async()=>fullLedger}]}};
await saved.ingest(allFile);await saved.ingest(allFile);
assert.equal(saved.state.journeys.length,3);
assert.deepEqual(Array.from(saved.state.journeys,r=>r.ticket.passengerOwner).sort(),["本人","非本人","待核对"].sort());
assert.equal(vm.runInContext("state.journeys.filter(personalPassenger).length",saved),1);
assert.equal(vm.runInContext(`personalPassenger({status:"travelled",ticket:{basis:"兑换支出绝对值 ÷ 100；非现金实付"}})`,saved),false);
assert.equal(vm.runInContext(`personalPassenger({status:"travelled",source:"manual"})`,saved),true);
assert.equal(L.matchOwner("测*","测试姓名"),"待核对");
assert.equal(L.matchOwner("测试旅客","测试姓名"),"非本人");assert.equal(L.matchOwner("测试姓名","测试姓名"),"本人");
const links=await Promise.all(['Web/index.html','Sources/RailwayAtlas/Views/RailwayPassportView.swift',ext+'README.md'].map(read));
for(const item of links){assert(item.includes(`/download/web-v0.9.0-r2/railway-passport-points-${manifest.version}.zip`));
  assert(item.includes('不能自动填写'));assert(item.includes('导出护照导入文件'));}
console.log('OK: restricted origin and permissions, local-only capture, fares, manual seats, exclusions, extension export → Web import, duplicate handling and in-app links.');
