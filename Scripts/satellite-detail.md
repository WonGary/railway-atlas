# 卫星边界数据复核与更新

在仓库根目录运行。底图影像、铁路站名和行政线各自维护。中国陆界和省界使用天地图。境外线形取自 UN Map 2019。Natural Earth 只辅助判断外国行政区名，不能用于替换国界。原始数据的比例尺、年代和授权要求见 Web/licenses/NOTICE.txt。

## 输入文件

- tdt2 是 https://dcxjegi.cn/portal/metadata/data_direct_download/899cdd10-14f1-4cfa-8a97-c652f59e7b4e 的 ZIP。使用 GeoJSON/中国_省.geojson。按连续边及其反向恢复原始顶点，沿用 Web/data/card-contours.json 的已定和未定分类。
- un-lines.json 和 limits.json 使用 https://services3.arcgis.com/7J7WB6yJX0pYke9q/arcgis/rest/services/Boundary_Lines/FeatureServer/0/query 。先查出 FID、ISO3CD 和 BDYTYP。前者取类型 1–4 排除 ISO3CD 含 CHN 的条目，后者仅取类型 9。按照 FID 升序，每组最多 32 条，outFields=FID,BDYTYP,ISO3CD，returnGeometry=true，outSR=4326，geometryPrecision=6，f=geojson。不设 maxAllowableOffset。逐批核对 ID 集合再合并，避免服务截断。类型 9 为主权基地界限，采用特殊界线符号。分类 8 是自治区域线，0 是海岸线，均不作为陆地国界。
- un-areas.json 来自同一服务目录的 Countries_and_Territories___boundary_areas_and_labels/FeatureServer/0/query。使用 FID 和 ISO3CD，每组 25 条，maxAllowableOffset=0.001，仅用于判定侧别。
- ne.zip 为 Natural Earth 5.1.1 的 https://naturalearth.s3.amazonaws.com/10m_cultural/ne_10m_admin_1_states_provinces.zip 。仅在国家与行政区匹配时添加中文行政区名。

## 重建

先确认概览数据 Web/satellite-labels/context.json 与 Sources/RailwayAtlas/Resources/satellite-context.json 同版。如果重建概览，须接着重建细节索引。使用 Python 3.12、shapely 2.1、pyshp 3。

    python3 Scripts/build-satellite-detail.py "$INPUT"
    python3 QA/check-frontier-data.py "$INPUT"
    node QA/check-frontier-grid.cjs
    node QA/check-frontiers.cjs
    node QA/check-frontier-loading.cjs
    node QA/check-station-scales.cjs
    node Scripts/generate-xcode.mjs --check

细节文件名由格网编号和 SHA-256 前 16 位生成。复核索引与分块一一对应，旧文件不得覆盖同名的新版本。浏览器以服务工作线程缓存已访问的分块，应用从签名包内的 frontiers 目录读取。两端均使用同一份文件。未确认两侧归属、未定界、特殊界线和急弯不强行标注。放大不会增加源数据本身的测量精度。

当前输入摘要（SHA-256）

    3af8294f9ad61cc2bf84c1bb7e4bbf86a6336c68d754b699a0e6ddc33ef81486  GeoJSON/中国_省.geojson
    adfbeb176ea13adfee1118407d3274b725923ce0890f610c9a6c6c37cc3d19c3  un-lines.json
    eac6d87b749c8f06029ff6cab39d54b224ac93d211ee5a6d6a2ffcb1436d5966  limits.json
    d7b4a05c745200e85b17a66329b9074fa0a3beff2c3ab4cca61253922e25ab26  un-areas.json
    efc59726337323058f9446210adc96673179cd344e053666ee3d28cb58ba2b05  ne.zip

## 2026-12-24 补充层

两端 context 的 supplement 与原始边界分开。新马水界采用 © OpenStreetMap contributors（ODbL，https://www.openstreetmap.org/copyright ）2026-12-23 18:29:58 UTC 的 SG 与 MY 两个国家关系共有的 9 条 maritime=yes 成员，保留 way 号和原始坐标，以蓝色虚线显示。查询为
`rel["ISO3166-1"="SG"]["admin_level"="2"]->.sg;rel["ISO3166-1"="MY"]["admin_level"="2"]->.my;way(r.sg)->.s;way(r.my)->.m;way.s.m;out geom;`。
北疆两个三国交点分别按概览和详细比例尺，从 UN 俄哈、俄蒙单端垂投到天地图中国陆界最近线段（详细格 47-24 中 15842→1309 和 17562→1316）。短虚线仅作比例尺衔接，不能用于测界，不改变原始陆界。重建时保留 supplement，底本变化后须重新核算接缝。
