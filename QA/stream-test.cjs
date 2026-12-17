const http=require("node:http"),assert=require("node:assert/strict");
require("../Web/assistant-stream.js");
const server=http.createServer(async(req,res)=>{
  let raw="";for await (const x of req)raw+=x;
  const body=JSON.parse(raw),model=body.model;
  const delay=ms=>new Promise(r=>setTimeout(r,ms));
  if(model==="idle"){await delay(2200);res.end();return}
  if(model==="total"){for(let i=0;i<10&&!res.destroyed;i++){res.write(":ping\n\n");await delay(300)}res.end();return}
  if(model==="401"||model==="504"){res.writeHead(+model);res.end("{}");return}
  if(!body.stream||model==="fallback"){res.writeHead(200,{"content-type":"application/json"});res.end(JSON.stringify({choices:[{message:{content:"你好"}}]}));return}
  res.writeHead(200,{"content-type":"text/event-stream"});
  const msg=obj=>"data: "+JSON.stringify(obj)+"\r\n\r\n";
  const claude=req.url.endsWith("/messages"),gpt=req.url.endsWith("/responses");
  if(claude)res.write(msg({type:"content_block_start",index:0,content_block:{type:"text",text:""}}));
  const delta=text=>msg(claude?{type:"content_block_delta",index:0,delta:{type:"text_delta",text}}:gpt?{type:"response.output_text.delta",delta:text}:{choices:[{delta:{content:text}}]});
  const b=Buffer.from(delta("你")),i=b.indexOf(Buffer.from("你"));
  res.write(b.subarray(0,i+1));await delay(30);res.write(b.subarray(i+1));
  await delay(480);
  if(model==="broken"){res.end();return}
  res.write(delta("好"));
  res.end(claude?msg({type:"message_delta",delta:{stop_reason:"end_turn"}})+msg({type:"message_stop"}):gpt?msg({type:"response.completed",response:{output_text:"你好"}}):"data: [DONE]\n\n");
});
server.listen(18239,"127.0.0.1",async()=>{
 if(process.argv.includes("--serve"))return;
 try{
 for(const [type,model] of [["responses","gpt"],["messages","claude"],["chat","deepseek"],["chat","doubao"],["chat","off"],["chat","fallback"],["chat","idle"],["chat","total"],["chat","401"],["chat","504"],["chat","broken"]]){
  const phases=[],chunks=[],time=Date.now();
  const p=AtlasResponse.start(model==="idle"?1:5,model==="total"?1:5,x=>phases.push(x),x=>chunks.push([x,Date.now()]));
  const failure={idle:"等待响应超时",total:"整体请求超时",401:"密钥",504:"网关超时",broken:"中断"}[model];
  try{
   const r=await AtlasResponse.request({protocol:type,title:model,endpoint:"http://127.0.0.1:18239/v1/"+type,streaming:model!=="off"},{},{model},p);
   assert(!failure);
   assert.equal(r.output_text??r.content?.[0].text??r.choices?.[0].message.content,"你好");
   if(!["off","fallback"].includes(model)){assert.equal(chunks[0][0],"你");assert(Date.now()-chunks[0][1]>200);assert(phases.some(x=>x.includes("正在生成")))}
  }catch(e){assert(failure&&e.message.includes(failure),model+" "+e.message)}
  finally{p.close()}
  console.log("PASS",model,Date.now()-time)
 }
 }finally{server.close()}
});
