const PREFIX="atlas-cnrail-shell-";
importScripts("./version.js");
const FILES=["index.html","viewer.css","viewer.js","pack.js","catalog.json","packs.json","pins.json","coarse.json","extras.json","README.md",
  ...Array.from({length:16},(_,i)=>`shape-${String(i).padStart(2,"0")}.json`)];
// This worker only controls its own reader, not the rest of Railway Atlas.
const CACHE=PREFIX+self.railOfflineEdition+"-3";
self.addEventListener("install",e=>e.waitUntil((async()=>{
  const c=await caches.open(CACHE);await c.addAll(FILES.map(f=>new Request(new URL(f,self.registration.scope),{cache:"reload"})));await self.skipWaiting();
})()));
self.addEventListener("activate",e=>e.waitUntil((async()=>{await self.clients.claim();for(const k of await caches.keys())if(k.startsWith(PREFIX)&&k!==CACHE)await caches.delete(k)})()));
self.addEventListener("fetch",e=>{
  if(e.request.cache==="no-store"||e.request.method!=="GET")return;
  const url=new URL(e.request.url);if(!url.href.startsWith(self.registration.scope))return;
  const path=url.pathname.slice(new URL(self.registration.scope).pathname.length)||"index.html";
  if(FILES.includes(path))e.respondWith((async()=>await (await caches.open(CACHE)).match(new URL(path,self.registration.scope))||fetch(e.request))());
});
