// Derived from OpenFreeMap Liberty and VersaTiles Colorful (CC0). See Liberty-LICENSE.md.
const satelliteStyles = {"openFreeMap":{"version":8,"glyphs":"https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf","sources":{"openmaptiles":{"type":"vector","url":"https://tiles.openfreemap.org/planet"}},"layers":[{"id":"waterway_line_label","type":"symbol","source":"openmaptiles","source-layer":"waterway","minzoom":10,"filter":["match",["geometry-type"],["LineString","MultiLineString"],true,false],"layout":{"symbol-placement":"line","symbol-spacing":350,"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Italic"],"text-letter-spacing":0.2,"text-max-width":5,"text-size":14},"paint":{"text-color":"#bde6fb","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"water_name_point_label","type":"symbol","source":"openmaptiles","source-layer":"water_name","filter":["match",["geometry-type"],["MultiPoint","Point"],true,false],"layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Italic"],"text-letter-spacing":0.2,"text-max-width":5,"text-size":["interpolate",["linear"],["zoom"],0,10,8,14]},"paint":{"text-color":"#bde6fb","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"water_name_line_label","type":"symbol","source":"openmaptiles","source-layer":"water_name","filter":["match",["geometry-type"],["LineString","MultiLineString"],true,false],"layout":{"symbol-placement":"line","symbol-spacing":350,"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Italic"],"text-letter-spacing":0.2,"text-max-width":5,"text-size":14},"paint":{"text-color":"#bde6fb","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"highway-name-minor","type":"symbol","source":"openmaptiles","source-layer":"transportation_name","minzoom":15,"filter":["all",["match",["geometry-type"],["LineString","MultiLineString"],true,false],["match",["get","class"],["minor","service","track"],true,false]],"layout":{"symbol-placement":"line","text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Regular"],"text-rotation-alignment":"map","text-size":["interpolate",["linear"],["zoom"],13,12,14,13],"text-keep-upright":true,"symbol-spacing":320,"text-max-angle":35},"paint":{"text-color":"#f0f2ef","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.35,"text-halo-blur":0.65}},{"id":"highway-name-major","type":"symbol","source":"openmaptiles","source-layer":"transportation_name","minzoom":12.2,"filter":["match",["get","class"],["primary","secondary","tertiary","trunk"],true,false],"layout":{"symbol-placement":"line","text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Regular"],"text-rotation-alignment":"map","text-size":["interpolate",["linear"],["zoom"],13,12,14,13],"text-keep-upright":true,"symbol-spacing":320,"text-max-angle":35},"paint":{"text-color":"#f0f2ef","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.35,"text-halo-blur":0.65}},{"id":"label_other","type":"symbol","source":"openmaptiles","source-layer":"place","minzoom":15,"filter":["match",["get","class"],["city","continent","country","state","town","village"],false,true],"layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Italic"],"text-letter-spacing":0.1,"text-max-width":9,"text-size":["interpolate",["linear"],["zoom"],8,9,12,10]},"paint":{"text-color":"#d9dee1","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label_village","type":"symbol","source":"openmaptiles","source-layer":"place","minzoom":9,"filter":["==",["get","class"],"village"],"layout":{"text-anchor":"bottom","text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Regular"],"text-max-width":8,"text-size":["interpolate",["exponential",1.2],["zoom"],7,10,11,12]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label_town","type":"symbol","source":"openmaptiles","source-layer":"place","minzoom":6,"filter":["==",["get","class"],"town"],"layout":{"text-anchor":"bottom","text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Regular"],"text-max-width":8,"text-size":["interpolate",["exponential",1.2],["zoom"],7,12,11,14]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label_state","type":"symbol","source":"openmaptiles","source-layer":"place","minzoom":5,"maxzoom":8,"filter":["==",["get","class"],"state"],"layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Italic"],"text-letter-spacing":0.2,"text-max-width":9,"text-size":["interpolate",["linear"],["zoom"],5,10,8,14]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label_city","type":"symbol","source":"openmaptiles","source-layer":"place","minzoom":3,"filter":["all",["==",["get","class"],"city"],["!=",["get","capital"],2]],"layout":{"text-anchor":"bottom","text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Regular"],"text-max-width":8,"text-offset":[0,-0.1],"text-size":["interpolate",["exponential",1.2],["zoom"],4,11,7,13,11,18]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label_city_capital","type":"symbol","source":"openmaptiles","source-layer":"place","minzoom":3,"filter":["all",["==",["get","class"],"city"],["==",["get","capital"],2]],"layout":{"text-anchor":"bottom","text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Bold"],"text-max-width":8,"text-offset":[0,-0.2],"text-size":["interpolate",["exponential",1.2],["zoom"],4,12,7,14,11,20]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label_country_3","type":"symbol","source":"openmaptiles","source-layer":"place","minzoom":2,"maxzoom":9,"filter":["all",["==",["get","class"],"country"],[">=",["get","rank"],3]],"layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Bold"],"text-max-width":6.25,"text-size":["interpolate",["linear"],["zoom"],3,9,7,17]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label_country_2","type":"symbol","source":"openmaptiles","source-layer":"place","maxzoom":9,"filter":["all",["==",["get","class"],"country"],["==",["get","rank"],2]],"layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Bold"],"text-max-width":6.25,"text-size":["interpolate",["linear"],["zoom"],2,9,5,17]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label_country_1","type":"symbol","source":"openmaptiles","source-layer":"place","maxzoom":9,"filter":["all",["==",["get","class"],"country"],["==",["get","rank"],1]],"layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-font":["Noto Sans Bold"],"text-max-width":6.25,"text-size":["interpolate",["linear"],["zoom"],1,9,4,17]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}}]},"versaTiles":{"version":8,"glyphs":"https://tiles.versatiles.org/assets/glyphs/{fontstack}/{range}.pbf","sources":{"versatiles-shortbread":{"type":"vector","tiles":["https://tiles.versatiles.org/tiles/osm-vector/{z}/{x}/{y}"],"minzoom":0,"maxzoom":14,"attribution":"<a href=\"https://www.openstreetmap.org/copyright\" target=\"_blank\">&copy; OpenStreetMap contributors</a>"}},"layers":[{"id":"label-street-residential","type":"symbol","source-layer":"street_labels","filter":["==",["get","kind"],"residential"],"minzoom":14.8,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-placement":"line","text-anchor":"center","text-size":["interpolate",["linear"],["zoom"],12,10,15,13],"text-font":["noto_sans_regular"],"text-rotation-alignment":"map","text-keep-upright":true,"symbol-spacing":320,"text-max-angle":35},"paint":{"text-color":"#f0f2ef","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.35,"text-halo-blur":0.65}},{"id":"label-street-unclassified","type":"symbol","source-layer":"street_labels","filter":["==",["get","kind"],"unclassified"],"minzoom":14.8,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-placement":"line","text-anchor":"center","text-size":["interpolate",["linear"],["zoom"],12,10,15,13],"text-font":["noto_sans_regular"],"text-rotation-alignment":"map","text-keep-upright":true,"symbol-spacing":320,"text-max-angle":35},"paint":{"text-color":"#f0f2ef","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.35,"text-halo-blur":0.65}},{"id":"label-street-tertiary","type":"symbol","source-layer":"street_labels","filter":["==",["get","kind"],"tertiary"],"minzoom":12,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-placement":"line","text-anchor":"center","text-size":["interpolate",["linear"],["zoom"],12,10,15,13],"text-font":["noto_sans_regular"],"text-rotation-alignment":"map","text-keep-upright":true,"symbol-spacing":320,"text-max-angle":35},"paint":{"text-color":"#f0f2ef","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.35,"text-halo-blur":0.65}},{"id":"label-street-secondary","type":"symbol","source-layer":"street_labels","filter":["==",["get","kind"],"secondary"],"minzoom":12,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-placement":"line","text-anchor":"center","text-size":["interpolate",["linear"],["zoom"],12,10,15,13],"text-font":["noto_sans_regular"],"text-rotation-alignment":"map","text-keep-upright":true,"symbol-spacing":320,"text-max-angle":35},"paint":{"text-color":"#f0f2ef","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.35,"text-halo-blur":0.65}},{"id":"label-street-primary","type":"symbol","source-layer":"street_labels","filter":["==",["get","kind"],"primary"],"minzoom":12,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-placement":"line","text-anchor":"center","text-size":["interpolate",["linear"],["zoom"],12,10,15,13],"text-font":["noto_sans_regular"],"text-rotation-alignment":"map","text-keep-upright":true,"symbol-spacing":320,"text-max-angle":35},"paint":{"text-color":"#f0f2ef","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.35,"text-halo-blur":0.65}},{"id":"label-street-trunk","type":"symbol","source-layer":"street_labels","filter":["==",["get","kind"],"trunk"],"minzoom":12,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-placement":"line","text-anchor":"center","text-size":["interpolate",["linear"],["zoom"],12,10,15,13],"text-font":["noto_sans_regular"],"text-rotation-alignment":"map","text-keep-upright":true,"symbol-spacing":320,"text-max-angle":35},"paint":{"text-color":"#f0f2ef","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.35,"text-halo-blur":0.65}},{"id":"label-water-area-major","type":"symbol","source-layer":"water_polygons_labels","filter":["all",["!=",["get","kind"],"glacier"],[">",["get","way_area"],1000000000]],"minzoom":4,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"center","symbol-placement":"point","text-size":["interpolate",["linear"],["zoom"],4,11,10,14],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#bde6fb","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-water-area-large","type":"symbol","source-layer":"water_polygons_labels","filter":["all",["!=",["get","kind"],"glacier"],[">",["get","way_area"],10000000],["<=",["get","way_area"],1000000000]],"minzoom":8,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"center","symbol-placement":"point","text-size":["interpolate",["linear"],["zoom"],8,10,12,13],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#bde6fb","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-water-area-medium","type":"symbol","source-layer":"water_polygons_labels","filter":["all",["!=",["get","kind"],"glacier"],[">",["get","way_area"],100000],["<=",["get","way_area"],10000000]],"minzoom":11,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"center","symbol-placement":"point","text-size":["interpolate",["linear"],["zoom"],11,10,14,12],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#bde6fb","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-water-area-small","type":"symbol","source-layer":"water_polygons_labels","filter":["all",["!=",["get","kind"],"glacier"],[">",["get","way_area"],0],["<=",["get","way_area"],100000]],"minzoom":14,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"center","symbol-placement":"point","text-size":["interpolate",["linear"],["zoom"],14,10,17,12],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#bde6fb","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-water-river","type":"symbol","source-layer":"water_lines_labels","filter":["in",["get","kind"],["literal",["river","canal"]]],"minzoom":12,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"center","symbol-placement":"line","text-size":["interpolate",["linear"],["zoom"],12,10,15,12],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#bde6fb","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-water-stream","type":"symbol","source-layer":"water_lines_labels","filter":["in",["get","kind"],["literal",["stream","ditch"]]],"minzoom":14,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"center","symbol-placement":"line","text-size":["interpolate",["linear"],["zoom"],14,9,17,11],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#bde6fb","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-place-neighbourhood","type":"symbol","source-layer":"place_labels","filter":["==",["get","kind"],"neighbourhood"],"minzoom":15,"maxzoom":18,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-sort-key":["-",["to-number",["get","population"],0]],"text-size":12,"text-font":["noto_sans_regular"]},"paint":{"text-color":"#d9dee1","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-place-quarter","type":"symbol","source-layer":"place_labels","filter":["==",["get","kind"],"quarter"],"minzoom":15,"maxzoom":16,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-sort-key":["-",["to-number",["get","population"],0]],"text-size":13,"text-font":["noto_sans_regular"]},"paint":{"text-color":"#d9dee1","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-place-suburb","type":"symbol","source-layer":"place_labels","filter":["==",["get","kind"],"suburb"],"minzoom":10,"maxzoom":15,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-sort-key":["-",["to-number",["get","population"],0]],"text-size":["interpolate",["linear"],["zoom"],11,11,13,14],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-place-hamlet","type":"symbol","source-layer":"place_labels","filter":["==",["get","kind"],"hamlet"],"minzoom":13,"maxzoom":18,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-sort-key":["-",["to-number",["get","population"],0]],"text-size":["interpolate",["linear"],["zoom"],10,11,12,14],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-place-village","type":"symbol","source-layer":"place_labels","filter":["==",["get","kind"],"village"],"minzoom":10,"maxzoom":16,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-sort-key":["-",["to-number",["get","population"],0]],"text-size":["interpolate",["linear"],["zoom"],9,11,12,14],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-place-town","type":"symbol","source-layer":"place_labels","filter":["==",["get","kind"],"town"],"minzoom":7,"maxzoom":15,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-sort-key":["-",["to-number",["get","population"],0]],"text-size":["interpolate",["linear"],["zoom"],8,11,12,14],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-boundary-state","type":"symbol","source-layer":"boundary_labels","filter":["in",["get","admin_level"],["literal",[4,"4"]]],"minzoom":3,"maxzoom":10,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"top","text-offset":[0,0.2],"text-padding":0,"text-optional":true,"text-size":["interpolate",["linear"],["zoom"],5,8,8,12],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-place-city","type":"symbol","source-layer":"place_labels","filter":["==",["get","kind"],"city"],"minzoom":6,"maxzoom":14,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-sort-key":["-",["to-number",["get","population"],0]],"text-size":["interpolate",["linear"],["zoom"],7,11,10,14],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-place-statecapital","type":"symbol","source-layer":"place_labels","filter":["==",["get","kind"],"state_capital"],"minzoom":4,"maxzoom":14,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-sort-key":["-",["to-number",["get","population"],0]],"text-size":["interpolate",["linear"],["zoom"],6,11,10,15],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-place-capital","type":"symbol","source-layer":"place_labels","filter":["==",["get","kind"],"capital"],"minzoom":4,"maxzoom":12,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"symbol-sort-key":["-",["to-number",["get","population"],0]],"text-size":["interpolate",["linear"],["zoom"],5,12,10,16],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-boundary-country-small","type":"symbol","source-layer":"boundary_labels","filter":["all",["in",["get","admin_level"],["literal",[2,"2"]]],["<=",["get","way_area"],10000000]],"minzoom":4,"maxzoom":10,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"top","text-offset":[0,0.2],"text-padding":0,"text-optional":true,"text-size":["interpolate",["linear"],["zoom"],4,8,5,11],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-boundary-country-medium","type":"symbol","source-layer":"boundary_labels","filter":["all",["in",["get","admin_level"],["literal",[2,"2"]]],["<",["get","way_area"],90000000],[">",["get","way_area"],10000000]],"minzoom":2,"maxzoom":10,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"top","text-offset":[0,0.2],"text-padding":0,"text-optional":true,"text-size":["interpolate",["linear"],["zoom"],3,8,5,12],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}},{"id":"label-boundary-country-large","type":"symbol","source-layer":"boundary_labels","filter":["all",["in",["get","admin_level"],["literal",[2,"2"]]],[">=",["get","way_area"],90000000]],"minzoom":2,"maxzoom":9,"source":"versatiles-shortbread","layout":{"text-field":["coalesce",["get","name"],["get","name:zh"],["get","name_en"]],"text-anchor":"top","text-offset":[0,0.2],"text-padding":0,"text-optional":true,"text-size":["interpolate",["linear"],["zoom"],2,8,5,13],"text-font":["noto_sans_regular"]},"paint":{"text-color":"#ffffff","text-halo-color":"rgba(22,30,35,0.91)","text-halo-width":1.6,"text-halo-blur":0.65}}]}};
function frontierKeys(camera) {
  const index=globalThis.atlasSatelliteContext?.detailIndex;
  if(!index || !camera || camera.zoom<6.8)return [];
  const {center,zoom,width,height}=camera, rad=Math.PI/180, unit=512*2**zoom/360;
  const mx=center[0],my=Math.asinh(Math.tan(center[1]*rad))/rad;
  const lat=y=>Math.atan(Math.sinh(y*rad))/rad;
  const dx=(width*.8+128)/unit,dy=(height*.8+128)/unit;
  const keys=[];
  for(let x=Math.floor((mx-dx+180)/5.625);x<=Math.floor((mx+dx+180)/5.625);x++) {
    for(let y=Math.floor((lat(my-dy)+90)/5.625);y<=Math.floor((lat(my+dy)+90)/5.625);y++){
      const key=((x%64+64)%64)+"-"+y;
      if(index[key])keys.push(key);
    }
  }
  return keys;
}

async function loadFrontiers(camera) {
  const data=globalThis.atlasSatelliteContext;
  if(!data?.detailIndex)return true;
  const keys=frontierKeys(camera), id=keys.join(","), epoch=(data.epoch||0)+1;
  data.epoch=epoch;
  if(data.coverage===id)return true;
  const cache=data.tileCache??=new Map();
  const read=async key=>{
    const {hash,bytes}=data.detailIndex[key];
    const file=key+"-"+hash.slice(0,16)+".json";
    const native=globalThis.webkit?.messageHandlers?.atlasFrontier;
    let body;
    if(native) body=new TextEncoder().encode(await native.postMessage(file));
    else {
      const r=await fetch("./satellite-labels/frontiers/"+file,{signal:AbortSignal.timeout(12000)});
      if(!r.ok)throw Error("边界分块不可用");
      body=new Uint8Array(await r.arrayBuffer());
    }
    if(body.length!==bytes)throw Error("边界分块长度不符");
    if(globalThis.crypto?.subtle){
      const digest=new Uint8Array(await crypto.subtle.digest("SHA-256",body));
      if([...digest].map(x=>x.toString(16).padStart(2,"0")).join("")!==hash)throw Error("边界分块校验失败");
    }
    return JSON.parse(new TextDecoder().decode(body));
  };
  const parts=new Array(keys.length);
  let cursor=0;
  async function worker(){
    while(cursor<keys.length && epoch===data.epoch){
      const i=cursor++,key=keys[i];
      let task=cache.get(key);
      if(task)cache.delete(key);
      else task=read(key);
      cache.set(key,task);
      if(cache.size>24)cache.delete(cache.keys().next().value);
      try {parts[i]=await task;}
      catch(e){if(cache.get(key)===task)cache.delete(key);throw e;}
    }
  }
  try {
    await Promise.all(Array.from({length:Math.min(4,keys.length)},worker));
    if(epoch!==data.epoch)return false;
    data.detail=Object.values(Object.assign({},...parts));
    data.coverage=id; data.localDetail=null;
    return true;
  } catch(e) {
    if(epoch===data.epoch){data.detail=null;data.coverage=null;data.localDetail=null;}
    return false;
  }
}

function satelliteDetail(camera, scale=1) {
  const features=[], result={type:"FeatureCollection",features};
  const blocks=globalThis.atlasSatelliteContext?.detail;
  if (!camera || camera.zoom<6.8) return result;
  const ctx=globalThis.atlasSatelliteContext;
  if (!blocks || ctx.coverage!==frontierKeys(camera).join(",")) {
    result.features=ctx.geo.features.filter(f=>f.geometry.type==="LineString");
    return result;
  }
  const {center,zoom,width,height}=camera;
  const prior=globalThis.atlasSatelliteContext.localDetail;
  const unit=512*2**zoom/360, radians=Math.PI/180;
  // Keep the old placement while panning only if all its characters still fit.
  const inside=g=>Math.abs(g[0]-center[0])*unit<width/2-12*scale &&
    Math.abs(Math.asinh(Math.tan(g[1]*radians))-Math.asinh(Math.tan(center[1]*radians)))*unit/radians<height/2-12*scale;
  if(prior && prior.zoom===zoom && prior.scale===scale && prior.width===width && prior.height===height &&
      Math.abs(prior.center[0]-center[0])*(512*2**zoom/360)<width*.14 &&
      Math.abs(prior.center[1]-center[1])*(512*2**zoom/360)<height*.14*Math.cos(center[1]*Math.PI/180) && prior.glyphs.every(inside)) return prior.result;
  const anchors=[];
  globalThis.atlasSatelliteContext.localDetail={center,zoom,width,height,scale,result,glyphs:anchors};
  const pixels=512*2**zoom/360, rad=Math.PI/180;
  const merc=lat=>Math.asinh(Math.tan(lat*rad))/rad;
  const cy=merc(center[1]), cx=center[0], w=width/2, h=height/2;
  const latitude=y=>Math.atan(Math.sinh(y*rad))/rad;
  const west=cx-(w*1.6+128)/pixels,east=cx+(w*1.6+128)/pixels;
  const south=latitude(cy-(h*1.6+128)/pixels),north=latitude(cy+(h*1.6+128)/pixels);
  for(const {kind,points} of [...(ctx.supplement?.water||[]),...(ctx.supplement?.detail||[])]) {
    features.push({type:"Feature",properties:{kind},geometry:{type:"LineString",coordinates:points}});
  }
  const runs=[], candidates=[], cells=new Map(), cellSize=160;
  function indexEdge(x,y,dx,dy){
    const ix=Math.floor(Math.max(-w-240,Math.min(x,x+dx))/cellSize);
    const iy=Math.floor(Math.max(-h-240,Math.min(y,y+dy))/cellSize);
    const ex=Math.floor(Math.min(w+240,Math.max(x,x+dx))/cellSize);
    const ey=Math.floor(Math.min(h+240,Math.max(y,y+dy))/cellSize);
    const edge=[x,y,dx,dy];
    for(let i=ix;i<=ex;i++)for(let j=iy;j<=ey;j++){
      const key=i*65536+j;
      if(!cells.has(key))cells.set(key,[]);
      cells.get(key).push(edge);
    }
  }
  for(const row of blocks) {
    const [a,b,c,d]=row.box;
    if(b>north||d<south)continue;
    const shift=360*Math.round((cx-(a+c)*.5)/360);
    if(a+shift>east||c+shift<west)continue;
    const coords=[], pts=[];
    let x=0,y=0,i=0;
    function delta(){
      let bit=0,k=0,t;
      do {t=row.path.charCodeAt(i++)-63;k|=(t&31)<<bit;bit+=5;} while(t>=32);
      return k%2?-(k+1)/2:k/2;
    }
    while(i<row.path.length){
      x+=delta();y+=delta();
      coords.push([x/1e6,y/1e6]);
      pts.push([(x/1e6+shift-cx)*pixels,(cy-merc(y/1e6))*pixels]);
    }
    features.push({type:"Feature",properties:{kind:row.kind},geometry:{type:"LineString",coordinates:coords}});
    if(zoom<8)continue;
    const province=row.kind==="province";
    const ok=row.sides && (!province || zoom>=9.5);
    const text=ok && row.sides.map(s=>s.split("|").slice(0,zoom>=10?2:1).join(" · "));
    const key=ok && row.sides.map(n=>n.split("|")[0]).sort().join("/");
    if(ok)runs.push({key,text,pts,province});
    for(let j=1;j<pts.length;j++){
      const [u,v]=pts[j-1], dx=pts[j][0]-u,dy=pts[j][1]-v,len=Math.hypot(dx,dy);
      if(len<.001 || Math.min(u,u+dx)>w+180 || Math.max(u,u+dx)<-w-180 ||
          Math.min(v,v+dy)>h+180 || Math.max(v,v+dy)<-h-180)continue;
      indexEdge(u,v,dx,dy);
    }
  }
  // Extend a run only across a shared endpoint with identical side metadata.
  // Short blocks from the spatial index must not create a break in the text.
  const paths=[];
  for(const line of runs){
    const prev=paths.at(-1), first=line.pts[0], last=prev?.pts.at(-1);
    if(last && first[0]===last[0] && first[1]===last[1] && prev.key===line.key &&
       prev.text[0]===line.text[0] && prev.text[1]===line.text[1])prev.pts.push(...line.pts.slice(1));
    else paths.push(line);
  }
  const em=12*scale;
  for(const path of paths) {
    const {pts,province}=path;
    path.arc=[0];
    for(let j=1;j<pts.length;j++){
      const [u,v]=pts[j-1], dx=pts[j][0]-u,dy=pts[j][1]-v,len=Math.hypot(dx,dy);
      const arc=path.arc.at(-1);path.arc.push(arc+len);
      if(len<.15 || Math.min(u,u+dx)>w || Math.max(u,u+dx)<-w ||
         Math.min(v,v+dy)>h || Math.max(v,v+dy)<-h)continue;
      const t=Math.max(0,Math.min(1,-(u*dx+v*dy)/(len*len)));
      const step=em*4/len;
      for(const f of len>em*4 ? [t,t-step,t+step,.5] : [t]){
        if(f<0||f>1)continue;
        const x=u+f*dx,y=v+f*dy;
        if(Math.abs(x)>w-10||Math.abs(y)>h-10)continue;
        candidates.push({path,at:arc+f*len,rank:Math.hypot(x,y)-Math.min(len,70)*.5+(province?130:0)});
      }
    }
  }
  function sample({pts,arc},dist){
    let lo=0,hi=arc.length-1;
    while(hi-lo>1){const mid=(lo+hi)>>1;if(arc[mid]<=dist)lo=mid;else hi=mid;}
    const t=Math.max(0,Math.min(1,(dist-arc[lo])/Math.max(1e-9,arc[hi]-arc[lo])));
    return [pts[lo][0]+(pts[hi][0]-pts[lo][0])*t,pts[lo][1]+(pts[hi][1]-pts[lo][1])*t];
  }
  function tangent(path,d){
    const a=sample(path,d-em*.52), b=sample(path,d+em*.52);
    return Math.atan2(b[1]-a[1],b[0]-a[0]);
  }
  function clear(x,y){
    const r=em*.58;
    for(let i=Math.floor((x-r)/cellSize);i<=Math.floor((x+r)/cellSize);i++)
      for(let j=Math.floor((y-r)/cellSize);j<=Math.floor((y+r)/cellSize);j++)
        for(const [u,v,dx,dy] of cells.get(i*65536+j)||[]){
          const t=Math.max(0,Math.min(1,((x-u)*dx+(y-v)*dy)/(dx*dx+dy*dy)));
          if(Math.hypot(u+t*dx-x,v+t*dy-y)<r)return false;
        }
    return true;
  }
  const accepted=[];
  function place({path,at},short) {
    const {key,province,arc}=path;
    const names=path.text.map(s=>short ? s.split(" · ")[0] : s);
    const chars=names.map(s=>Array.from(s.replaceAll(" · ","·")));
    const half=Math.max(...chars.map(c=>c.length))*em*.55;
    if(arc.at(-1)<half*2)return false;
    at=Math.max(half,Math.min(at,arc.at(-1)-half));
    const [x,y]=sample(path,at);
    if(accepted.some(a=>Math.hypot(a.x-x,a.y-y)<(a.key===key?850:410)*Math.max(1,scale)))return false;
    const theta=tangent(path,at), dir=Math.cos(theta)<0?-1:1;
    const glyphs=[];
    for(let side=0;side<2;side++){
      const run=chars[side],offset=(side===0?-1:1)*em*.84;
      let prev=null;
      for(let i=0;i<run.length;i++){
        const dist=at+dir*(i-(run.length-1)/2)*em*1.10;
        const [u,v]=sample(path,dist),angle=tangent(path,dist);
        const gx=u-Math.sin(angle)*offset,gy=v+Math.cos(angle)*offset;
        if(Math.abs(gx)>w-em || Math.abs(gy)>h-em || Math.cos(theta-angle)<.78 || !clear(gx,gy))return false;
        if(prev && (Math.cos(prev.angle-angle)<.93 || Math.hypot(gx-prev.x,gy-prev.y)<em*.88))return false;
        prev={x:gx,y:gy,angle};
        const rot=Math.atan2(dir*Math.sin(angle),dir*Math.cos(angle))/rad;
        glyphs.push({type:"Feature",geometry:{type:"Point",coordinates:[((cx+gx/pixels+540)%360)-180,latitude(cy-gy/pixels)]},
          properties:{kind:"pair",glyph:run[i],angle:rot,province,side}});
      }
    }
    glyphs[0].properties.caption=names.join("\n\n");
    features.push(...glyphs);
    anchors.push(...glyphs.map(g=>g.geometry.coordinates));
    accepted.push({x,y,key});
    return true;
  }
  const limit=Math.max(1,Math.min(5,Math.floor(width*height/230000)));
  candidates.sort((a,b)=>a.rank-b.rank);
  for(const short of [false,true]){
    for(const candidate of candidates){
      if(accepted.length>=limit)break;
      if(short && (candidate.path.province || !candidate.path.text.some(s=>s.includes(" · "))))continue;
      place(candidate,short);
    }
  }
  return result;
}

function satelliteLabelStyle(source, prefersChinese, labelScale = 1, camera) {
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
    const minzoom = Math.max(layer.minzoom || 0, state ? 5 :
      /village|hamlet/.test(layer.id) ? 10 : /town/.test(layer.id) ? 8 :
      /city$/.test(layer.id) ? 5 : /capital/.test(layer.id) ? 5 : 6);
    ordinary.push({...layer,minzoom,filter:["all",...tests],
      layout:{...layer.layout,"text-size":scaledSize(layer.layout["text-size"]),
        ...(place && prefersChinese ? {"text-field":field} : {})}});
  }
  // Only build the GeoJSON once. A language change keeps both line sources.
  if (!data.geo) {
    const features = [...data.lines,...(data.supplement?.water||[]),...(data.supplement?.overview||[])].map(({kind,points})=>({type:"Feature",properties:{kind},
      geometry:{type:"LineString",coordinates:points}}));
    for (const {x,y,...p} of data.labels) features.push({type:"Feature",properties:p,
      geometry:{type:"Point",coordinates:[x,y]}});
    data.geo={type:"FeatureCollection",features};
  }
  const context={type:"geojson",data:data.geo,maxzoom:12,tolerance:.35};
  const boundaries = ["province","border","separation","pending","maritime","junction"].flatMap(kind=>{
    const province=kind==="province", dash=kind==="maritime"||kind==="junction"||kind==="separation"||kind==="pending";
    const width = province ? .65 : 1.35;
    return [true,false].map(halo=>({
      id:"atlas-"+kind+(halo?"-halo":""),type:"line",source:"atlas",
      minzoom:province?5:kind==="maritime"?4:0,filter:["==",["get","kind"],kind],
      layout:{"line-join":"round"},
      paint:{"line-color":halo?"#162031":kind==="maritime"?"#95e6ff":province?"#f4e7cd":"#ffdc95",
        "line-width":["interpolate",["linear"],["zoom"],1,width*.6+(halo?1.4:0),8,width+(halo?1.6:0)],
        "line-opacity":halo?.48:province?.51:.93,...(dash?{"line-dasharray":halo?[2,1.5]:[4,3]}:{})}
    }));
  });
  const labels = ["place","admin","region","country"].flatMap(kind=>{
    const sizes={country:16,region:15,admin:13,place:12};
    const levels = new Set(data.labels.filter(p=>p.kind===kind).map(p=>p.lo));
    return [...levels].sort((a,b)=>b-a).map(lo=>({
      id:"atlas-"+kind+"-"+lo,type:"symbol",source:"atlas",minzoom:kind==="country" && lo===1 ? 0 : kind==="country" ? lo : Math.max(5,lo),
      maxzoom:data.labels.find(p=>p.kind===kind&&p.lo===lo).hi,
      filter:["all",["==",["get","kind"],kind],["==",["get","lo"],lo]],
      layout:{"text-field":["get","name"],"text-font":source==="versaTiles"?["noto_sans_regular"]:["Noto Sans Regular"],
        "text-size":scaledSize(sizes[kind]),"text-padding":kind==="place"?5:9,"text-max-width":7,
        "text-letter-spacing":kind==="country"?.14:.04},
      paint:{"text-color":kind==="place"?"#ffffff":"#fff0c5","text-halo-color":"#182431","text-halo-width":1.6}
    }));
  });
  const detail={type:"geojson",data:satelliteDetail(camera,scale),maxzoom:19,tolerance:.12,buffer:128};
  const lines=data.detailIndex ? boundaries.flatMap(layer=>[
    {...layer,maxzoom:7},{...layer,id:layer.id+"-detail",source:"frontier",minzoom:7}
  ]) : boundaries;
  const pair={id:"atlas-border-names",source:"frontier",type:"symbol",minzoom:8,
    filter:["==",["get","kind"],"pair"],layout:{
      "text-field":["get","glyph"],"text-font":source==="versaTiles"?["noto_sans_regular"]:["Noto Sans Regular"],
      "text-size":scaledSize(12),"text-max-width":40,"text-line-height":1.48,
      "text-rotate":["get","angle"],"text-rotation-alignment":"map","text-padding":1,"text-allow-overlap":true,
      "text-justify":"center","text-anchor":"center"
    },paint:{"text-color":["case",["get","province"],"#fff8df","#ffe8ab"],
      "text-halo-color":"#10202b","text-halo-width":1.7}};
  return {...style,sources:{...style.sources,atlas:context,frontier:detail},layers:[...lines,...ordinary,...labels,pair]};
}
