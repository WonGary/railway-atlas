let nativeIndex;
function nativeStation(name, archive) {
  if (archive) nativeIndex=RailLibrary.index(JSON.parse(archive));
  const coords=new Map(atlasRailDirectory.names.map((n,i)=>[n,atlasRailDirectory.coordinates[i]]));
  const send=(body)=>window.webkit?.messageHandlers?.stationAction?.postMessage(body);
  StationPanel.mount(document.getElementById("board"),name,{library:nativeIndex,coordinate:n=>coords.get(n),
    locate:(_rows,line,names,fit,date)=>send({mode:"line",line,names,fit,date}),
    endLine:line=>send({mode:"endLine",line}),
    trainAction:async(data,origin,mode,station,from,to)=>{
      const payload={mode,train:data.number,date:origin,station,from,to,
        stops:data.stops.map(([station,arrival,departure])=>({station,arrival:arrival??null,departure:departure??null}))};
      if(data.local && Number.isSafeInteger(data.id)){
        // The JS display plan lacks provider codes and line IDs. Resolve the
        // exact service in the native snapshot instead of sending a partial plan.
        payload.serviceID=data.id;payload.edition=data.edition;
      }else if(data.local){
        if(data.plan)payload.routing=data.plan;
      }else payload.trip=data.id;
      if(!window.webkit?.messageHandlers?.stationAction)throw Error("车站面板尚未连接，请重新打开。");
      return await send(payload);
    }});
}
