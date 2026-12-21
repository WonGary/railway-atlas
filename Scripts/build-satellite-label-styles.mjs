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
function satelliteLabelStyle(source, prefersChinese, labelScale = 1) {
  const scale = Math.max(.75, Math.min(1.8, labelScale));
  // Preserve top-level zoom interpolation and all stop positions.
  function scaledSize(value = 16) {
    if (typeof value === "number") return value * scale;
    if (value[0] === "interpolate")
      return value.map((v,i)=>i>=4 && i%2===0 ? scaledSize(v) : v);
    return scale === 1 ? value : ["*",value,scale];
  }
  const style = satelliteStyles[source], data = globalThis.atlasSatelliteContext;
  if (!data) throw Error("卫星地名资料缺失");
  const within = rings => ["within", {type:"MultiPolygon",coordinates:rings.map(ring=>[ring])}];
  const exempt = ["!",within(data.protected)];
  const admin = ["!",within(data.admin)];
  const field = ["case", ...["name:zh-Hans","name_zh-Hans","name:zh","name_zh","name","name_en","name:en"]
    .flatMap(k=>[["!=",["string",["get",k],""],""],["get",k]]), ""];
  const ordinary = [];
  for (const layer of style.layers) {
    // The built-in atlas owns country labels in both language modes.
    if (layer.id.includes("country")) continue;
    const place = ["place","place_labels","boundary_labels"].includes(layer["source-layer"]);
    const state = ["label_state","label-boundary-state"].includes(layer.id);
    const tests = [exempt];
    if (layer.filter) tests.push(layer.filter);
    if (state) tests.push(admin);
    const minzoom = Math.max(layer.minzoom || 0, state ? 4 :
      /village|hamlet/.test(layer.id) ? 10 : /town/.test(layer.id) ? 8 :
      /city$/.test(layer.id) ? 5 : /capital/.test(layer.id) ? 3 : 0);
    ordinary.push({...layer,minzoom,filter:["all",...tests],
      layout:{...layer.layout,"text-size":scaledSize(layer.layout["text-size"]),
        ...(place && prefersChinese ? {"text-field":field} : {})}});
  }
  // Only build the GeoJSON once. A language change keeps both line sources.
  if (!data.geo) {
    const features = data.lines.map(({kind,points})=>({type:"Feature",properties:{kind},
      geometry:{type:"LineString",coordinates:points}}));
    for (const {x,y,...p} of data.labels) features.push({type:"Feature",properties:p,
      geometry:{type:"Point",coordinates:[x,y]}});
    data.geo={type:"FeatureCollection",features};
  }
  const context={type:"geojson",data:data.geo,maxzoom:12,tolerance:.35};
  const boundaries = ["province","border","separation","pending"].flatMap(kind=>{
    const province=kind==="province", dash=kind==="separation"||kind==="pending";
    const width = province ? .65 : 1.35;
    return [true,false].map(halo=>({
      id:"atlas-"+kind+(halo?"-halo":""),type:"line",source:"atlas",
      minzoom:province?4:0,filter:["==",["get","kind"],kind],
      layout:{"line-join":"round"},
      paint:{"line-color":halo?"#162031":province?"#f4e7cd":"#ffdc95",
        "line-width":["interpolate",["linear"],["zoom"],1,width*.6+(halo?1.4:0),8,width+(halo?1.6:0)],
        "line-opacity":halo?.48:province?.51:.93,...(dash?{"line-dasharray":halo?[2,1.5]:[4,3]}:{})}
    }));
  });
  const labels = ["place","admin","region","country"].flatMap(kind=>{
    const sizes={country:16,region:15,admin:13,place:12};
    const levels = new Set(data.labels.filter(p=>p.kind===kind).map(p=>p.lo));
    return [...levels].sort((a,b)=>b-a).map(lo=>({
      id:"atlas-"+kind+"-"+lo,type:"symbol",source:"atlas",minzoom:lo,
      maxzoom:data.labels.find(p=>p.kind===kind&&p.lo===lo).hi,
      filter:["all",["==",["get","kind"],kind],["==",["get","lo"],lo]],
      layout:{"text-field":["get","name"],"text-font":source==="versaTiles"?["noto_sans_regular"]:["Noto Sans Regular"],
        "text-size":scaledSize(sizes[kind]),"text-padding":kind==="place"?5:9,"text-max-width":7,
        "text-letter-spacing":kind==="country"?.14:.04},
      paint:{"text-color":kind==="place"?"#ffffff":"#fff0c5","text-halo-color":"#182431","text-halo-width":1.6}
    }));
  });
  return {...style,sources:{...style.sources,atlas:context},layers:[...boundaries,...ordinary,...labels]};
}

const script = "// Derived from OpenFreeMap Liberty and VersaTiles Colorful (CC0). See Liberty-LICENSE.md.\n"
  + "const satelliteStyles = " + JSON.stringify(styles) + ";\n" + satelliteLabelStyle.toString() + "\n";
for (const path of ["../Sources/RailwayAtlas/Resources/SatelliteLabels/styles.js", "../Web/satellite-labels/styles.js"]) {
  await writeFile(new URL(path, import.meta.url), script);
}
