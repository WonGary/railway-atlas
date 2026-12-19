// Regenerate the bundled text layers from the providers' published styles.
import {readFile, writeFile} from "node:fs/promises";
const inputs = [
  ["openFreeMap", "https://tiles.openfreemap.org/styles/liberty", "openmaptiles",
    /^(highway-name-(major|minor)|waterway_line_label|water_name_.*|label_.*)$/],
  ["versaTiles", "https://tiles.versatiles.org/styles/colorful/style.json", "versatiles-shortbread",
    /^label-(street-(residential|unclassified|tertiary|secondary|primary|trunk)|water-.*|place-.*|boundary-.*)$/]
];
const styles = {};
for (const [i, [id, url, sourceKey, include]] of inputs.entries()) {
  const path = process.argv[2 + i];
  const style = path ? JSON.parse(await readFile(path, "utf8")) : await (await fetch(url)).json();
  const layers = style.layers.filter(l => l.type === "symbol" && include.test(l.id)).map(l => {
    const {layout, paint, ...layer} = l;
    const road = /street_labels|transportation_name/.test(l["source-layer"]);
    const water = /water/.test(l["source-layer"]);
    const local = /neighbourhood|quarter|label_other/.test(l.id);
    const minor = /residential|unclassified|name-minor/.test(l.id);
    const textLayout = Object.fromEntries(Object.entries(layout).filter(([k]) => !k.startsWith("icon-")));
    textLayout["text-field"] = ["coalesce", ["get", "name"], ["get", "name:zh"], ["get", "name_en"]];
    delete textLayout["text-transform"];
    if (road) {
      textLayout["text-rotation-alignment"] = "map";
      textLayout["text-keep-upright"] = true;
      textLayout["symbol-spacing"] = 320;
      textLayout["text-max-angle"] = 35;
    }
    if (local || minor) layer.minzoom = Math.max(layer.minzoom ?? 0, local ? 15 : 14.8);
    return {...layer, layout: textLayout, paint: {
      "text-color": water ? "#bde6fb" : local ? "#d9dee1" : road ? "#f0f2ef" : "#ffffff",
      "text-halo-color": "rgba(22,30,35,0.91)",
      "text-halo-width": road ? 1.35 : 1.6, "text-halo-blur": 0.65
    }};
  });
  const {type, tiles, minzoom, maxzoom, url: tileJSON, attribution} = style.sources[sourceKey];
  if (!layers.some(l => l.layout["symbol-placement"] === "line")) throw Error(`Missing road labels in ${id}`);
  styles[id] = {version: 8, glyphs: style.glyphs, sources: {
    [sourceKey]: {type, tiles, minzoom, maxzoom, url: tileJSON, attribution}}, layers};
}
// Keep the bundled Web and WKWebView renderers on the same label rules.
function satelliteLabelStyle(source, prefersChinese) {
  const style = satelliteStyles[source];
  if (!prefersChinese) return style;
  // OpenMapTiles uses colons, Shortbread underscores. Skip empty translations too.
  const keys = ["name:zh-Hans", "name_zh-Hans", "name:zh", "name_zh", "name", "name_en", "name:en"];
  const field = ["case", ...keys.flatMap(key => [
    ["!=", ["string", ["get", key], ""], ""], ["get", key]
  ]), ""];
  return {...style, layers: style.layers.map(layer => {
    if (!["place", "place_labels", "boundary_labels"].includes(layer["source-layer"])) return layer;
    return {...layer, layout: {...layer.layout, "text-field": field}};
  })};
}

const script = "// Derived from OpenFreeMap Liberty and VersaTiles Colorful (CC0). See Liberty-LICENSE.md.\n"
  + "const satelliteStyles = " + JSON.stringify(styles) + ";\n" + satelliteLabelStyle.toString() + "\n";
for (const path of ["../Sources/RailwayAtlas/Resources/SatelliteLabels/styles.js", "../Web/satellite-labels/styles.js"]) {
  await writeFile(new URL(path, import.meta.url), script);
}
