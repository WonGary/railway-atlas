"use strict";
const host = window.webkit.messageHandlers.satelliteLabels;
const surface = document.getElementById("map");
let map, activeSource, activeChinese, activeSize, revision, captured, captureTimer;
function captureFrame() {
  if (!map || !revision || captured === revision || !map.isStyleLoaded()) return;
  const features = map.queryRenderedFeatures().filter(f => f.layer.type === "symbol");
  if (!features.length && !map.areTilesLoaded()) return;
  captured = revision;
  clearTimeout(captureTimer);
  const canvas = map.getCanvas();
  host.postMessage({
    revision, png: canvas.toDataURL("image/png").split(",")[1], count: features.length,
    roads: [...new Set(features.filter(f => f.layer.layout["symbol-placement"] === "line"
      && /street_labels|transportation_name/.test(f.sourceLayer)).map(f => f.properties.name).filter(Boolean))].slice(0, 32)
  });
}
window.renderLabels = function(request) {
  const {source, prefersChinese, labelScale=1, width, height, scale, center, zoom} = request;
  revision = request.revision;
  surface.style.width = width + "px";
  surface.style.height = height + "px";
  if (!map) {
    activeSource = source;
    activeChinese = prefersChinese;
    activeSize = labelScale;
    map = new maplibregl.Map({
      container: surface, style: satelliteLabelStyle(source, prefersChinese, labelScale), center, zoom,
      interactive: false, attributionControl: false, fadeDuration: 0, pixelRatio: scale,
      localIdeographFontFamily: "PingFang SC, Hiragino Sans, sans-serif",
      canvasContextAttributes: {preserveDrawingBuffer: true, alpha: true}
    });
    map.on("idle", captureFrame);
    map.on("error", event => host.postMessage({error: String(event.error?.message || "地图资源加载失败").slice(0, 200)}));
  } else {
    if (activeSource !== source || activeChinese !== prefersChinese || activeSize !== labelScale) {
      map.setStyle(satelliteLabelStyle(source, prefersChinese, labelScale), {diff: activeSource === source});
      activeSource = source;
      activeChinese = prefersChinese;
      activeSize = labelScale;
    }
    if (map.getPixelRatio() !== scale) map.setPixelRatio(scale);
    map.resize();
    map.jumpTo({center, zoom});
  }
  map.triggerRepaint();
  clearTimeout(captureTimer);
  captureTimer = setTimeout(captureFrame, 1800);
};
host.postMessage({ready: true});
