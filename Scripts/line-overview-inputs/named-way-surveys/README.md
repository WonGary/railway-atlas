# 有线路名的 OSM 补充轨道

这里保存离线铁路提取中缺失、能按同名实际轨道重建的测绘数据。来源：OpenStreetMap contributors，ODbL 1.0，经 QLever 的 `osm-planet` 快照读取。App 随包读取生成结果，不依赖在线查询。

`yanqing-20261210.json` 包含 15 条标签为 `railway=rail`、`name=延庆线` 且无 `service` 标签的轨道。查询见 `yanqing-geometry.rq`。`yanqing-nodes.tsv` 与 `yanqing-nodes.rq` 保留这批轨道当次快照中的版本、节点编号和顺序，用于区分真实交会和仅在地图上相交的轨道。时间是采集日期，不是线路开通日期或列车运行日。

用仓库的 `Scripts/build-line-overviews.py` 离线重建。指定线路时请输出到空目录；这种模式生成的是局部目录，不能覆盖整套 32 个分片。未取得轨迹的线路保留缺口。
