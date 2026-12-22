# 原生铁路快速预览

从仓库根目录运行。保留 Web/data/rail 下的 world-z2、world-z4、world-z6 和对应的 speed 文件。用 Scripts/rail-first.rq 和 Scripts/rail-first-lines.rq 从 https://qlever.dev/api/osm-planet 取得车站和干线，保存制表符分隔的结果，干线用 gzip 压缩。应核对实际行数和同一服务查询的总数，分批读取时检查相邻批次的接缝及重复标识。

    python3 Scripts/build-rail-first.py stations.tsv main.tsv.gz
    python3 QA/check-rail-first.py
    node Scripts/generate-xcode.mjs --check

构建需要 Shapely 2 和 Python 3。2026-12-22 这次提取了 1,131,871 条干线查询结果，其中 1,131,849 条适合绘制的线要素。车站取 76,250 个有名称的 station 节点，不计地铁及轻轨等已排除的记录。来源及许可见应用 NOTICE.txt。没有将线路概览、站点快照并入详细图源的 SQLite 缓存。

索引为小端序，起始标识 RAILV002，之后为连续的 UInt32 偏移，取相邻两项得到该格在载荷中的字节区间。各层按列再按行排列。Z2/Z4/Z6 对应 1024 单位概览，Z7 车站格保存 OSM 节点标识、经纬度和 UTF-8 名称。最后一组 Z7 干线格以 16384 单位编码，保留外包框供放大时筛选。Z8 至 Z12 使用这组干线，Z10 起显示快照站点。轨道概览仅生成显示路径，不为实乘径路提供证据。

预览构建可将 RailwayPublicSourcePaused 设为 true，停止向明确拒绝本应用的默认铁路瓦片端点发起请求。独立备用图源、用户已许可的其他来源和本地缓存仍可使用。恢复默认图源前需确认其服务授权。
