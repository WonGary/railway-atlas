"use strict";
importScripts("amtrak.js");
self.onmessage=async event=>{
  try{
    if(event.data.size>64*1024*1024)throw Error("文件过大");
    const data=AmtrakFeed.parse(new Uint8Array(await event.data.arrayBuffer()));
    self.postMessage({data});
  }catch{self.postMessage({error:"无法验证 Amtrak 官方 GTFS.zip，请检查文件和版本。"})}
};
