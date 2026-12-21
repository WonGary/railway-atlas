// Leaflet owns the camera and the railway layers. MapLibre draws only the
// native app's place/road symbols on a transparent, non-interactive surface.
const AtlasSatelliteOverlay = (() => {
  let runtime;
  function loadScript(file, ready) {
    if (ready()) return Promise.resolve();
    return new Promise((resolve,reject) => {
      const tag=document.createElement("script"); tag.src=`./satellite-labels/${file}`;
      tag.onload=resolve; tag.onerror=()=>{tag.remove();reject(Error("地名组件未能载入"));};
      document.head.append(tag);
    });
  }
  function load() {
    return runtime ??= Promise.all([
      loadScript("maplibre-gl.js",()=>!!globalThis.maplibregl),
      loadScript("styles.js",()=>typeof satelliteLabelStyle==="function"),
      fetch("./satellite-labels/context.json").then(async response=>{
        if (!response.ok) throw Error("卫星地名资料未载入");
        globalThis.atlasSatelliteContext=await response.json();
      })
    ]).catch(e=>{runtime=null;throw e;});
  }
  const Labels=L.Layer.extend({
    options:{attribution:AtlasVectorBasemap.openFreeMapAttribution},
    setLabelScale(scale) {
      if (this._labelScale === scale) return;
      this._labelScale = scale;
      clearTimeout(this._sizeTimer);
      if (this._labelsMap) this._sizeTimer = setTimeout(()=>{
        this._labelsMap?.setStyle(satelliteLabelStyle("openFreeMap",this._prefersChinese,this._labelScale));
      },80);
    },
    setPrefersChinese(enabled) {
      if (this._prefersChinese === enabled) return;
      this._prefersChinese = enabled;
      // The hybrid layers share one renderer, even across imagery switches.
      this._labelsMap?.setStyle(satelliteLabelStyle("openFreeMap", enabled, this._labelScale));
    },
    onAdd(map) {
      let pane=map.getPane("satellitePlaceLabels");
      if(!pane){pane=map.createPane("satellitePlaceLabels");pane.style.zIndex="203";pane.style.pointerEvents="none";}
      const surface=this._surface=document.createElement("div");
      surface.style.cssText="position:absolute;overflow:hidden;background:transparent;pointer-events:none";
      surface.inert=true;surface.setAttribute("aria-hidden","true");pane.append(surface);
      const note=document.getElementById("satelliteLabelWarning");
      const warn=()=>{if(this._surface===surface)note.hidden=false;};
      const sync=this._sync=()=>{
        if(this._surface!==surface)return;
        const size=map.getSize(), c=map.getCenter(), zoom=map.getZoom()-1;
        L.DomUtil.setPosition(surface,map.containerPointToLayerPoint([0,0]));
        const resized=this._width!==size.x||this._height!==size.y;
        if(resized){this._width=size.x;this._height=size.y;surface.style.width=`${size.x}px`;surface.style.height=`${size.y}px`;}
        const gl=this._labelsMap;if(!gl)return;
        if(resized)gl.resize();
        const old=gl.getCenter();
        if(Math.abs(gl.getZoom()-zoom)>1e-7||Math.abs(old.lat-c.lat)>1e-7||Math.abs(old.lng-c.lng)>1e-7)
          gl.jumpTo({center:[c.lng,c.lat],zoom});
      };
      sync();map.on("move resize viewreset zoom",sync);
      load().then(()=>{
        if(this._surface!==surface)return;
        const c=map.getCenter();
        const gl=this._labelsMap=new maplibregl.Map({
          container:surface,style:satelliteLabelStyle("openFreeMap", this._prefersChinese, this._labelScale),center:[c.lng,c.lat],zoom:map.getZoom()-1,
          interactive:false,attributionControl:false,fadeDuration:0,
          localIdeographFontFamily:"PingFang SC, Microsoft YaHei, sans-serif",
          canvasContextAttributes:{alpha:true}
        });
        gl.on("error",warn);
        gl.on("idle",()=>{if(this._surface===surface&&gl.isStyleLoaded()&&gl.queryRenderedFeatures().length)note.hidden=true;});
        sync();
      }).catch(warn);
    },
    onRemove(map) {
      clearTimeout(this._sizeTimer);
      map.off("move resize viewreset zoom",this._sync);
      const surface=this._surface;this._surface=null;this._width=this._height=null;
      this._labelsMap?.remove();this._labelsMap=null;surface?.remove();
      document.getElementById("satelliteLabelWarning").hidden=true;
    }
  });
  return {create:()=>new Labels()};
})();
