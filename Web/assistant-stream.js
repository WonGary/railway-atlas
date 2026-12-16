// One timer budget covers all tool continuations. Idle time restarts on any bytes.
globalThis.AtlasResponse = (() => {
  function start(idle,total,onStatus,onText) {
    const controller=new AbortController(), started=performance.now();
    let idleTimer,phase="正在等待首个响应",failure="",answer="",paint;
    const stop=reason=>{if(!controller.signal.aborted){failure=reason;controller.abort();}};
    const reset=()=>{clearTimeout(idleTimer);idleTimer=setTimeout(()=>stop("等待响应超时，连续 "+idle+" 秒未收到数据。"),idle*1000)};
    const tick=()=>onStatus(phase+" · "+Math.floor((performance.now()-started)/1000)+" 秒");
    const clock=setInterval(tick,1000),deadline=setTimeout(()=>stop("整体请求超时（"+total+" 秒）。"),total*1000);
    tick();reset();
    return {
      signal:controller.signal,reset,stop,
      headers(){phase="服务已响应，正在处理";tick()},
      append(s){if(!s)return;const first=!answer;answer+=s;phase="正在生成";
        if(first){tick();onText(answer)}
        else if(!paint)paint=setTimeout(()=>{paint=null;onText(answer)},60);
      },
      get failure(){return failure},
      get partial(){return answer},
      close(){clearTimeout(paint);clearTimeout(deadline);clearTimeout(idleTimer);clearInterval(clock)}
    };
  }
  function events(proto,progress) {
    let name="",lines=[],done=false,result=null,text="",reason="";
    const blocks=[],inputs=new Map();
    function consume(line){
      if(done)return;
      if(line.startsWith("event:")){name=line.slice(6).trim();return}
      if(line.startsWith("data:")){lines.push(line.slice(5).replace(/^ /,""));return}
      if(line)return;
      const raw=lines.join("\n"),event=name;
      lines=[];name="";
      if(!raw)return;
      if(raw==="[DONE]"){done=true;return}
      let obj;
      try{obj=JSON.parse(raw)}catch{throw new Error("流式响应格式异常，可关闭流式输出后重试。")}
      const type=obj.type||event,d=obj.delta||{},i=obj.index??0;
      if(obj.error||type==="error"||type==="response.failed"){
        const id=obj.error?.type||obj.error?.code;
        throw new Error(["invalid_api_key","authentication_error"].includes(id)?"密钥认证失败，请检查 API Key。":
          /timeout/.test(id)?"服务端超时。":"服务在生成中返回了错误。");
      }
      const choice=obj.choices?.[0];
      if(choice?.finish_reason)reason=choice.finish_reason;
      let piece=choice?.delta?.content||"";
      if(type==="response.output_text.delta"||type==="response.refusal.delta")piece=d;
      if(type==="response.completed"){result=obj.response;done=true}
      if(type==="response.incomplete")throw new Error("回答未完成，请检查输出上限。");
      if(type==="content_block_start"){
        blocks[i]=obj.content_block;
        if(blocks[i]?.type==="text")piece=blocks[i].text||"";
      }
      if(type==="content_block_delta"){
        const b=blocks[i]??={type:"text",text:""};
        if(d.type==="text_delta"){piece=d.text||"";b.text=(b.text||"")+piece}
        if(d.type==="citations_delta"&&d.citation)(b.citations??=[]).push(d.citation);
        if(d.type==="input_json_delta")inputs.set(i,(inputs.get(i)||"")+d.partial_json);
        if(d.type==="thinking_delta")b.thinking=(b.thinking||"")+d.thinking;
        if(d.type==="signature_delta")b.signature=d.signature;
      }
      if(type==="message_delta")reason=d.stop_reason||reason;
      if(type==="message_stop")done=true;
      if(typeof piece==="string"&&piece){text+=piece;progress.append(piece)}
    }
    return {consume,get done(){return done},finish(){
      consume("");
      if(!done&&!(proto==="chat"&&reason))throw new Error("流式连接提前中断，已保留问题。");
      if(reason==="length")throw new Error("模型输出达到上限。");
      if(proto==="messages"){
        for(const [i,data] of inputs)if(data)blocks[i].input=JSON.parse(data);
        return {content:blocks,stop_reason:reason};
      }
      if(proto==="responses")return result?.output || result?.output_text ? result:{output_text:text};
      return {choices:[{message:{content:text},finish_reason:reason}]};
    }};
  }
  async function request(profile,headers,body,progress) {
    progress.reset();
    try {
      const r=await fetch(profile.endpoint,{method:"POST",redirect:"error",credentials:"omit",headers,
        body:JSON.stringify({...body,stream:profile.streaming!==false}),signal:progress.signal});
      if(!r.ok){
        const hint=r.status===401?"密钥认证失败，请核对 API Key。":r.status===403?"访问被拒绝，请核对密钥权限。":
          [408,504,524].includes(r.status)?"服务端或网关超时。":r.status===429?"请求受限，请检查额度。":
          [400,422].includes(r.status)&&profile.streaming!==false?"请检查模型和参数。中转不支持 SSE 时可关闭流式输出。":"服务商未能完成请求。";
        await r.body?.cancel().catch(()=>{});
        throw new Error(profile.title+" HTTP "+r.status+" · "+hint);
      }
      progress.headers();progress.reset();
      if(!r.body)return await r.json();
      const reader=r.body.getReader(),decoder=new TextDecoder(),parser=events(profile.protocol||"chat",progress);
      let buffer="",stream=null,size=0;
      try {
        while(!parser.done){
          const {done,value}=await reader.read();
          if(value){progress.reset();size+=value.byteLength}
          if(size>8388608)throw new Error("回答过大，请缩小问题。");
          buffer+=decoder.decode(value,{stream:!done});
          if(stream===null&&buffer.trimStart())stream=!/^[\[{]/.test(buffer.trimStart());
          if(stream){
            const parts=buffer.split(/\r\n|\n/);buffer=parts.pop();
            for(const line of parts)parser.consume(line);
          }
          if(done)break;
        }
        if(!stream)return JSON.parse(buffer);
        if(buffer)parser.consume(buffer);
        return parser.finish();
      } finally {await reader.cancel().catch(()=>{})}
    } catch(e) {
      if(progress.failure)throw new Error(progress.failure);
      if(e instanceof TypeError)throw new Error("连接失败或中断，请检查服务地址、网络和跨域权限。");
      if(e instanceof SyntaxError)throw new Error("响应格式不正确，请核对协议和接口地址。");
      throw e;
    }
  }
  return {start,request,events};
})();
