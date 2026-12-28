/* node Design/OperatorMarks/check.cjs — uses only the local checkout */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const root = path.resolve(__dirname, "../..");
const rows = require(path.join(root,"Web/data/operator-marks.json"));
const full = rows.some(row=>row.id==="lcr");
const data = require("./catalog.json");
class Node {
  constructor(){this.children=[];this.dataset={};}
  append(node){this.children.push(node);}
  prepend(node){node.parent=this;this.children.unshift(node);}
  setAttribute(){}
  remove(){this.parent.children=this.parent.children.filter(n=>n!==this);}
  addEventListener(){}
}
const script=fs.readFileSync(path.join(root,"Web/operator-marks.js"),"utf8");
function testContext(online){
  let count=0;
  const ctx={document:{createElement:()=>new Node()},fetch:async url=>{
    assert.equal(url,"./data/operator-marks.json");
    ++count;return {ok:online,json:async()=>rows};
  }};
  vm.runInNewContext(script,ctx);
  async function lookup(name){
    const el=new Node();
    ctx.OperatorMarks.mark(el,name);
    await new Promise(resolve=>setImmediate(resolve));
    return el.children.flatMap(e=>e.children.map(i=>i.dataset.mark));
  }
  return {lookup,count:()=>count};
}
(async()=>{
  const api=testContext(true);
  const local=[
    ["北京地铁","bj"],["北京市地铁运营有限公司","bj"],["上海地铁","sh"],["南昌地铁","nc"],
    ["中国铁路南昌局集团有限公司","cr"],["ＪＲ","jr"],["JR 东海（本站区段）","jrc"],
    ["JR West","jrw"],["JR東日本","jre"],["JR北海道","jrh"],["JR四国","jrs"],["JR九州","jrq"],["JR貨物","jrf"],
    ["厦门BRT","xmbrt"],["JR東日本;JR西日本；JR 東日本","jre","jrw"]
  ];
  const review=[["南昌中铁穗城轨道交通建设运营有限公司","crsr"],["CRSR","crsr"],["BJMTR","bjmtr"],["LCR","lcr"],["广州BRT","gbrt"],["郑州快速公交","zzbrt"]];
  for(const [name,...want] of local)assert.deepEqual(await api.lookup(name),want,name);
  for(const [name,...want]of review)assert.deepEqual(await api.lookup(name),full?want:[],name);
  for(const s of ["","BRT","地铁","上海申凯公共交通运营管理有限公司","南昌中铁穗城设备维修公司","北京京城地铁有限公司","CRRC","JR East Logistics","__proto__","constructor","<img src=x>"])
    assert.deepEqual(await api.lookup(s),[],s);
  assert.equal(api.count(),1);
  assert.deepEqual(await testContext(false).lookup("北京地铁"),[]);
  assert.deepEqual(rows.map(x=>x.id),data.filter(r=>full||r.included).map(r=>r.id));
  for(const entry of rows)for(const alias of entry.aliases)assert.deepEqual(await api.lookup(alias),[entry.id],alias);
  console.log("PASS",rows.length,"marks, aliases, separate operators, missing assets and negative controls");
})().catch(e=>{console.error(e);process.exitCode=1});
