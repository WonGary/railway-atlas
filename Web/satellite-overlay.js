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
    lead(x,y){
      // Quantize direction to avoid resizing the WebGL framebuffer on each turn.
      this._lead=Math.abs(x)>Math.abs(y)?[Math.sign(x),0]:[0,Math.sign(y)];
      clearTimeout(this._leadExpiry);
      this._leadExpiry=setTimeout(()=>{this._lead=null;if(this._surface)this._sync();},650);
    },
    _camera(){
      if(this._lead&&this._cameraBounds)return this._cameraBounds;
      const c=this._map.getCenter(), size=this._map.getSize();
      return {center:[c.lng,c.lat],zoom:this._map.getZoom()-1,width:size.x,height:size.y};
    },
    _style(){
      this._lastCamera=this._camera();this._lastDetail=null;
      return satelliteLabelStyle("openFreeMap",this._prefersChinese,this._labelScale,this._lastCamera);
    },
    async _refreshDetail(force=false){
      const gl=this._labelsMap, source=gl?.getSource("frontier");
      if(!source)return;
      const c=this._camera(), last=this._lastCamera;
      if(!force && last && c.zoom===last.zoom && c.width===last.width && c.height===last.height &&
         c.center[0]===last.center[0] && c.center[1]===last.center[1])return;
      this._lastCamera=c;
      const serial=(this._serial||0)+1;this._serial=serial;
      // A jump to an uncached region must not leave the new viewport blank.
      const keys=frontierKeys(c);
      if (c.zoom>=7 && keys.join(",")!==atlasSatelliteContext.coverage &&
          keys.some(key=>!atlasSatelliteContext.tileCache?.has(key)) && this._lastDetail) {
        const overview=satelliteDetail(c,this._labelScale);
        source.setData(overview);this._lastDetail=overview;
      }
      const ready=await loadFrontiers(c);
      if(this._serial!==serial || this._labelsMap!==gl || source!==gl.getSource("frontier"))return;
      const note=document.getElementById("satelliteLabelWarning");
      if(ready && this._detailUnavailable) {
        note.textContent=this._noteText; note.hidden=true;
      }
      this._detailUnavailable=!ready;
      if(!ready){
        note.textContent="详细边界暂未载入，当前显示概览线。";note.hidden=false;
      }
      if(c.zoom>=6.8 || last?.zoom>=6.8) {
        const next=satelliteDetail(c,this._labelScale);
        if(next!==this._lastDetail)source.setData(next);
        this._lastDetail=next;
      }
    },
    setLabelScale(scale) {
      if (this._labelScale === scale) return;
      this._labelScale = scale;
      clearTimeout(this._sizeTimer);
      if (this._labelsMap) this._sizeTimer = setTimeout(()=>{
        this._labelsMap?.setStyle(this._style());
        this._refreshDetail(true);
      },80);
    },
    setPrefersChinese(enabled) {
      if (this._prefersChinese === enabled) return;
      this._prefersChinese = enabled;
      // The hybrid layers share one renderer, even across imagery switches.
      this._labelsMap?.setStyle(this._style());
      this._refreshDetail(true);
    },
    onAdd(map) {
      let pane=map.getPane("satellitePlaceLabels");
      if(!pane){pane=map.createPane("satellitePlaceLabels");pane.style.zIndex="203";pane.style.pointerEvents="none";}
      const surface=this._surface=document.createElement("div");
      surface.style.cssText="position:absolute;overflow:hidden;background:transparent;pointer-events:none";
      surface.inert=true;surface.setAttribute("aria-hidden","true");pane.append(surface);
      const note=document.getElementById("satelliteLabelWarning");
      this._noteText=note.textContent;
      this._retryOnline=()=>{if(this._detailUnavailable)this._refreshDetail(true);};
      window.addEventListener("online",this._retryOnline);
      const warn=()=>{if(this._surface===surface)note.hidden=false;};
      const sync=this._sync=()=>{
        if(this._surface!==surface)return;
        const size=map.getSize(), zoom=map.getZoom()-1;
        const [x,y]=this._lead||[0,0], w=Math.round(size.x*.5*x), h=Math.round(size.y*.5*y);
        const c=this._lead?map.containerPointToLatLng([(size.x+w)/2,(size.y+h)/2]):map.getCenter();
        L.DomUtil.setPosition(surface,map.containerPointToLayerPoint([Math.min(0,w),Math.min(0,h)]));
        size.x+=Math.abs(w);size.y+=Math.abs(h);
        this._cameraBounds={center:[c.lng,c.lat],zoom,width:size.x,height:size.y};
        const resized=this._width!==size.x||this._height!==size.y;
        if(resized){this._width=size.x;this._height=size.y;surface.style.width=`${size.x}px`;surface.style.height=`${size.y}px`;}
        const gl=this._labelsMap;if(!gl)return;
        if(resized)gl.resize();
        const old=gl.getCenter();
        if(Math.abs(gl.getZoom()-zoom)>1e-7||Math.abs(old.lat-c.lat)>1e-7||Math.abs(old.lng-c.lng)>1e-7)
          gl.jumpTo({center:[c.lng,c.lat],zoom});
        // Coalesce rapid camera events while still updating during a long drag.
        if (!this._detailTimer) this._detailTimer=setTimeout(()=>{
          this._detailTimer=null;this._refreshDetail();
        },90);
      };
      sync();map.on("move resize viewreset zoom",sync);
      load().then(()=>{
        if(this._surface!==surface)return;
        const c=map.getCenter();
        const gl=this._labelsMap=new maplibregl.Map({
          container:surface,style:this._style(),center:[c.lng,c.lat],zoom:map.getZoom()-1,
          interactive:false,attributionControl:false,fadeDuration:0,
          localIdeographFontFamily:"PingFang SC, Microsoft YaHei, sans-serif",
          canvasContextAttributes:{alpha:true}
        });
        gl.on("error",warn);
        gl.on("style.load",()=>this._refreshDetail(true));
        gl.on("idle",()=>{if(this._surface===surface&&!this._detailUnavailable&&gl.isStyleLoaded()&&gl.queryRenderedFeatures().length)note.hidden=true;});
        sync();
      }).catch(warn);
    },
    onRemove(map) {
      clearTimeout(this._leadExpiry);this._lead=null;
      clearTimeout(this._sizeTimer);
      window.removeEventListener("online",this._retryOnline);
      this._detailUnavailable=false;
      document.getElementById("satelliteLabelWarning").textContent=this._noteText;
      clearTimeout(this._detailTimer);this._detailTimer=null;this._serial=(this._serial||0)+1;
      map.off("move resize viewreset zoom",this._sync);
      const surface=this._surface;this._surface=null;this._width=this._height=null;
      this._labelsMap?.remove();this._labelsMap=null;surface?.remove();
      document.getElementById("satelliteLabelWarning").hidden=true;
    }
  });
  return {create:()=>new Labels()};
})();
