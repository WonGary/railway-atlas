let nativeIndex;
function nativeStation(name, archive) {
  if (archive) nativeIndex=RailLibrary.index(JSON.parse(archive));
  const coords=new Map(atlasRailDirectory.names.map((n,i)=>[n,atlasRailDirectory.coordinates[i]]));
  const send=(body)=>window.webkit?.messageHandlers?.stationAction?.postMessage(body);
  StationPanel.mount(document.getElementById("board"),name,{library:nativeIndex,coordinate:n=>coords.get(n),
    locate:(_rows,line,names,fit,date)=>send({mode:"line",line,names,fit,date}),
    endLine:line=>send({mode:"endLine",line}),
    trainAction:(data,origin,mode,station,from,to)=>send({mode,train:data.number,date:origin,station,from,to,
      trip:typeof data.id==="string" && /^[A-Za-z0-9]{12}$/.test(data.id) ? data.id : undefined,routing:data.plan,
      stops:data.stops.map(([station,arrival,departure])=>({station,arrival,departure}))})});
}
