const VERSION = "1.1.4";
if(typeof importScripts==="function")importScripts("station-directory/rail-offline/version.js");
const SHELL = `railway-atlas-web-${VERSION}-6-${self.railOfflineEdition}-stable-catalog2-frontiers3-profile3-ops9-corridors2-vista2-credits-marks2-release-ofm`;
// Retain immutable track, station and timetable chunks. City projections are versioned below.
const DETAILS = "railway-atlas-detail-0.7.0";
const base = self.registration.scope;
const address = path => new URL(path, base).href;
const coreFiles = [
  "operator-marks.js","data/operator-marks.json","licenses/operator-marks.json",
  "assistant-stream.js","roam-encoding.js","roam-feed.js","games/chronology.json",
  ...["index.html","viewer.css","viewer.js","README.md","pack.js","map-bridge.js","catalog.json","packs.json","coarse.json","pins.json","extras.json","version.js",...Array.from({length:16},(_,i)=>`shape-${String(i).padStart(2,"0")}.json`)].map(n=>"station-directory/rail-offline/"+n),
  "assistant-reader/markdown-it.min.js","assistant-reader/render.js","assistant-reader/reader.css",
  "index.html","guide/index.html","guide/features.html","guide/points.html","guide/reader.css","guide/filter.js",
  "release/index.html","release/catalog.json","styles.css","ticket-typography.css","app.js","library.js","vendor/leaflet.js","vendor/leaflet.css","vendor/vector.js",
  "fonts/AtlasTicketSong.woff2","fonts/AtlasTicketHei.woff2",
  "fonts/RailSpecimenTrain-Regular.ttf","fonts/RailSpecimenBody-Regular.ttf","fonts/RailSpecimenFare-Regular.ttf","data/specimen-editor.js",
  "dated-calendar.js","data/dated-calendar.json","dated-timetable.js","data/timetable-editions.json",
  "postcard-editor.js","ticket/index.html","ticket/site.css",
  "ticket-face.js","paper-ticket.js","sale-code.js","ticket-vault.js","data/ticket-stock.js","data/station-transliterations.js","vendor/qrcode-generator.js","journey-keepsakes.js","year-review.js","line-focus.js","route-profile.js","metro-handoff.js","metro-updates.js","metro-source.js","metro-loader.js","card-map.js",
  "station-directory/national.js","station-directory/print-station-codes.json","station-directory/ticket-sale-codes.json","data/journey-aliases.js","station-directory/cnrail.js","station-directory/catalog.js","station-directory/panel.js","station-directory/panel.css","station-directory/paper-scan.js","station-directory/paths.js","station-directory/paths/manifest.js",
  "map-preferences.js","map-hit.js","station-labels.js","rail-layers.js","vector-basemap.js","satellite-overlay.js","satellite-labels/maplibre-gl.js","satellite-labels/maplibre-gl.css","satellite-labels/styles.js","satellite-labels/context.json","station-board.js","corridor-board.js","station-directory/major/corridors/engine.js",
  "station-directory/major/corridors/catalog.json","station-directory/major/corridors/dates.js","station-directory/major/corridors/loading.js","station-directory/major/major.js","station-directory/major/amtrak.js","station-directory/major/import-worker.js","station-directory/operations.js","cache-client.js",
  "line-station-lookup.js","station-directory/station-query.rq","station-directory/line-entry-pins.json",
  "station-directory/section-router.js","station-directory/sections/index.json","station-directory/overviews/index.json",
  ...Array.from({length:32},(_,i)=>`station-directory/overviews/${String(i).padStart(2,"0")}.json`),
  "world-rail.js","packed-rail.js","station-layout-layer.js","data/station-layouts.js",
  "rail-games.js","games/transfer-coverage.js","games/outlines.json",
  "games/ways-chengdu.json","games/ways-guangzhou.json","games/ways-hangzhou.json","games/ways-nanjing.json",
  "games/ways-shanghai.json","games/ways-shenzhen.json","games/ways-wuhan.json","games/ways-xian.json",
  "history-network.js","run-info.js","route-inspector.js","data/history-network/index.json",
  "journey-guide.js","station-directory/journey-guide-core.js","station-directory/journey-places.json",
  "data/history-network/beijing.json","data/history-network/hongkong.json","data/history-network/jinan.json",
  "data/history-network/macao.json","data/history-network/qingdao.json","data/history-network/tokyo.json",
  "data/railway-experience-corridors.json","data/railway-experience-routes.json","data/railway-experience-timetables.json",
  "data/china-metro-overview.json","data/metro-index.json","data/metro/macao.json","data/rail/index.json"
];
const mapExtras = [
  "data/card-contours.json","station-directory/card-geography.json","station-directory/lines/index.json","station-directory/lines/physical-lines.json","timetable-package.mjs","cache-worker.mjs",
  "data/rail/detail/index.json","data/rail/world-z2.json","data/rail/world-z4.json","data/rail/world-z6.json",
  "data/rail/speed-z2.json","data/rail/speed-z4.json","data/rail/speed-z6.json",
  "data/station-layouts.json","data/world-stations/index.json",
  "vendor/sqlite/index.mjs","vendor/sqlite/sqlite3.wasm","vendor/sqlite/sqlite3-opfs-async-proxy.js",
  "manifest.webmanifest","touch.png","icon-192.png","icon-512.png","vendor/vector.mjs","track-match.mjs",
  "licenses/NOTICE.txt","licenses/components.txt","licenses/NATIONAL-METRO-LICENCE.txt","licenses/METRO-PALETTE-LICENCE.txt","licenses/QR-Code-Generator.txt","licenses/TICKET-FONTS.txt",
  "data/discovery.json"
];
// Large station and service tables are cached on first use. Their download
// must not stall the first offline shell or invalidate an existing installation.
const serviceTables = ["operations.json","world-stations.json","major/index.json","major/fr.json","major/nl.json","major/stations.json"].map(name=>"station-directory/"+name);
const files = [...coreFiles, ...mapExtras, ...serviceTables];

async function cacheFiles(cache, paths, concurrency, optional = false) {
  const queue = paths[Symbol.iterator]();
  async function next() {
    for (const path of queue) {
      const url = address(path);
      try {
        if (!await cache.match(url)) await cache.add(new Request(url, {cache:"no-cache"}));
      } catch (error) {
        if (!optional) throw error;
      }
    }
  }
  await Promise.all(Array.from({length:concurrency}, next));
}

self.addEventListener("install", event => {
  event.waitUntil((async () => {
    const cache = await caches.open(SHELL);
    await cacheFiles(cache, coreFiles, 6);
    await self.skipWaiting();
  })());
});

let pendingWarmup;
function warmMap() {
  if (!pendingWarmup) pendingWarmup = (async () => {
    const cache = await caches.open(SHELL);
    const index = await cache.match(address("data/rail/index.json"));
    const {tiles} = await index.json();
    await cacheFiles(cache, [...tiles.map(tile => "data/rail/" + tile.file), ...mapExtras], 3, true);
  })().finally(() => { pendingWarmup = null; });
  return pendingWarmup;
}

self.addEventListener("message", event => {
  if (event.data === "warm-offline-map") event.waitUntil(warmMap());
});

self.addEventListener("activate", event => {
  event.waitUntil((async () => {
    // Keep compatible indexes and any plans already fetched by this build.
    // Older NL/FR tables have no complete arrival times.
    const available=await caches.keys();
    const active=await caches.open(SHELL);
    for(const key of available){
      if(key===SHELL||!key.startsWith("railway-atlas-web-"))continue;
      const sameBuild=key.startsWith("railway-atlas-web-1.1.4-6-")||key.startsWith("railway-atlas-web-1.1.4-5-")||key.startsWith("railway-atlas-web-1.1.4-3-")||(key.startsWith("railway-atlas-web-1.1.4-1-")&&key.endsWith("-ops9"))||key.startsWith("railway-atlas-web-1.1.4-2-");
      if(!sameBuild&&!key.startsWith("railway-atlas-web-1.1.3-1-"))continue;
      const old=await caches.open(key);
      for(const path of serviceTables){
        if(!sameBuild&&/major\/(nl|fr)\.json$/.test(path))continue;
        const url=address(path);
        try{
          const copy=await old.match(url);
          if(copy?.ok&&!(await active.match(url)))await active.put(url,copy);
        }catch{ /* First-use loading remains available. */ }
      }
    }
    for (const key of available) {
      if (/^railway-atlas-(web|detail)-/.test(key) && key !== SHELL && key !== DETAILS) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", event => {
  const {request} = event;
  if (request.method !== "GET" || !request.url.startsWith(base)) return;
  const {pathname} = new URL(request.url);
  const path = pathname.slice(new URL(base).pathname.length);
  const pages={"":"index.html","index.html":"index.html","ticket/":"ticket/index.html","ticket/index.html":"ticket/index.html",
    "guide/":"guide/index.html","guide/index.html":"guide/index.html","guide/features.html":"guide/features.html",
    "release/":"release/index.html","release/index.html":"release/index.html"};
  if (request.cache==="no-store" && (path==="station-directory/major/corridors/plans.json" || path.startsWith("station-directory/rail-offline/") || path.startsWith("data/rail/"))) return;
  if (request.mode === "navigate" && Object.hasOwn(pages,path)) {
    event.respondWith((async () => {
      const cache = await caches.open(SHELL);
      const page = await cache.match(address(pages[path]));
      if (!page) return fetch(request);
      // File servers may canonicalize index.html to "./". A navigation in
      // manual redirect mode rejects that cached redirect chain when offline.
      return page.redirected ? new Response(page.body, {headers:page.headers, status:page.status}) : page;
    })());
  } else if (/^station-directory\/major\/corridors\/tracks\/[a-z]+-[a-f0-9]{16}\.json$/.test(path)) {
    event.respondWith((async()=>{
      const key=address(path),cache=await caches.open(DETAILS);
      const hit=await cache.match(key);
      async function matches(r){
        if(!r?.ok||r.redirected)return false;
        const data=await r.clone().arrayBuffer();
        if(data.byteLength>2000000)return false;
        const sum=new Uint8Array(await crypto.subtle.digest("SHA-256",data));
        return path.endsWith([...sum.slice(0,8)].map(b=>b.toString(16).padStart(2,"0")).join("")+".json");
      }
      if(hit&&await matches(hit))return hit;
      if(hit)await cache.delete(key);
      const r=await fetch(request);
      if(await matches(r))try{await cache.put(key,r.clone())}catch{}
      return r;
    })());
  } else if (/^satellite-labels\/frontiers\/\d+-\d+-[a-f0-9]{16}\.json$/.test(path)) {
    event.respondWith((async()=>{
      const cache=await caches.open(SHELL),key=address(path);
      const hit=await cache.match(key);
      if(hit)return hit;
      const r=await fetch(request);
      if(r.ok && !r.redirected) {
        const bytes=await r.clone().arrayBuffer();
        const sum=new Uint8Array(await crypto.subtle.digest("SHA-256",bytes));
        if(path.endsWith([...sum.slice(0,8)].map(b=>b.toString(16).padStart(2,"0")).join("")+".json"))
          try{await cache.put(key,r.clone());}catch{}
      }
      return r;
    })());
  } else if (files.includes(path) || /^data\/rail\/4-\d+-\d+\.pbf$/.test(path)) {
    event.respondWith((async () => {
      const cache = await caches.open(SHELL);
      const key = address(path);
      const refreshOverview=request.cache==="reload" && /^station-directory\/overviews\/(?:index|\d{2})\.json$/.test(path);
      const refreshRoam=request.cache==="no-cache" && /^(?:station-directory\/national\.js|games\/outlines\.json|data\/history-network\/.+\.json)$/.test(path);
      const boundary = path === "data/card-contours.json";
      const hit = !refreshOverview && !refreshRoam && await cache.match(key);
      if (hit && !boundary) return hit;
      if (hit && boundary) {
        const digest = await crypto.subtle.digest("SHA-256", await hit.clone().arrayBuffer());
        if (Array.from(new Uint8Array(digest), x=>x.toString(16).padStart(2,"0")).join("") === "bc57f2b0b12869061a936ddac2167d32c661807bd4d1b44e8923dea40a0ce6be") return hit;
        await cache.delete(key);
      }
      let response;
      try { response = await fetch(request); }
      catch { return (refreshRoam && await cache.match(key)) || new Response(null, {status:503}); }
      if (response.ok && !response.redirected) {
        try {
          if(refreshOverview)await response.clone().json();
          if(!refreshRoam) await cache.put(key, response.clone());
        } catch { /* An incomplete refreshed overview must not replace an offline copy. */ }
      }
      return response;
    })());
  } else if (/^station-directory\/(?:prefix\/\d{1,3}|boards\/(?:fr|nl)_\d{1,2}_-?\d+_-?\d+)-[0-9a-f]{16}\.json$/.test(path) || /^station-directory\/(?:lines|paths|sections)\/(?:[A-Z0-9]+|physical)-[0-9a-f]{12}\.json$/.test(path) || /^data\/(?:rail\/detail\/\d+-\d+-[0-9a-f]{12}\.json|metro\/[a-z0-9-]+\.json|regions\/[a-z-]+\.railmap|world-stations\/(?:sg-lta-)?-?\d+_-?\d+\.[0-9a-f]{12}\.json)$/.test(path)) {
    event.respondWith((async () => {
      const cache = await caches.open(DETAILS);
      const cacheKey=path.startsWith("data/metro/") ? address(path+"?edition="+VERSION) : request;
      const hit = await cache.match(cacheKey);
      if (hit) return hit;
      // Offline areas can lack station or track chunks. Let the caller retain the
      // currently drawn features and retry later without rejecting the fetch event.
      let response;
      try {
        response = await fetch(request);
      } catch {
        return new Response(null, {status: 503, headers: {"Cache-Control":"no-store"}});
      }
      if (response.ok && !response.redirected) {
        try { await cache.put(cacheKey,response.clone()); } catch { /* A full cache still permits online use. */ }
      }
      return response;
    })());
  }
});
