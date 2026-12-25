// Re-check an explicit selection of saved, public KTZ timetable tables.
// Store just the dated facts and source hashes. Never package raw pages.
const fs=require("node:fs"),path=require("node:path"),crypto=require("node:crypto"),assert=require("node:assert/strict");
const web=path.resolve(__dirname,"../../Web/station-directory/major/corridors");
const folder=process.argv[2],check=process.argv.includes("--check");
if(!folder)throw Error("Specify a directory of board/detail .txt + .proof pairs.");
const seed=require(web+"/catalog.json");
require(web+"/dates.js");
const records=[],inputs=new Map(),checks=[];
const read=name=>JSON.parse(fs.readFileSync(path.join(folder,name+".proof")));
for(const key of fs.readdirSync(folder).filter(n=>/^detail-\d{7}-20\d\d-\d\d-\d\d-\d{3,4}[А-ЯЁ]-\d{4}\.proof$/u.test(n)).sort()){
  const head=read(key.slice(0,-6)),train=head.train,date=head.date;
  const replies=[],proof=[];
  for(let i=0;i<=7;i++){
    const q=CorridorDates.next(seed,train,date,head.retrieved.slice(0,10),replies);
    if(q.record){
      records.push(q.record);checks.push({train,date,inputs:proof});break;
    }
    assert(i<7,"too many source requests");
    const name=q.train?["detail",q.station,q.day,q.train,q.time.slice(0,5).replace(":","")].join("-"):["board",q.station,q.day].join("-");
    const raw=fs.readFileSync(path.join(folder,name+".txt")),p=read(name);
    assert.equal(crypto.createHash("sha256").update(raw).digest("hex"),p.cleanSHA256);
    assert.equal(p.station,q.station);assert.equal(p.date,q.day);assert.equal(p.train,q.train??null);
    assert.equal(p.when,q.time??null);assert.match(p.sha256,/^[a-f0-9]{64}$/);
    inputs.set(name,{station:q.station,day:q.day,...(q.train?{train:q.train,time:q.time}:{}),
      retrieved:p.retrieved,sha256:p.sha256,tableSHA256:p.cleanSHA256});
    proof.push(name);replies.push(raw.toString("utf8"));
  }
}
assert(records.length);CorridorDates.merge(seed,records);
function emit(file,obj){
  const bytes=JSON.stringify(obj)+"\n";
  if(check)assert.equal(fs.readFileSync(file,"utf8"),bytes);
  else fs.writeFileSync(file,bytes);
}
emit(path.join(web,"plans.json"),records);
emit(path.join(__dirname,"dated-sources.json"),{inputs:Object.fromEntries(inputs),checks});
console.log("Verified",records.length,"dated trains,",inputs.size,"distinct source tables,",
  checks.reduce((s,r)=>s+r.inputs.length,0),"source checks");
