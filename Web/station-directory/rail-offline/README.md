# 铁道漫游 · 全国铁路离线包

1.1 增加的 `passenger-track-v1.json` 供铁路护照推算参考径路，覆盖安徽、湖北、江苏和江西的部分线路。几何、道岔和线路关系来自 © OpenStreetMap contributors，派生库按 [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/) 提供。车次与端点另据 [Chinese Railway GTFS](https://github.com/wensimehrp/chinese-railway-gtfs)（wensimehrp，CC BY 4.0）核对。各区域输入摘要见文件的 sources 字段。历史资料不足时，推算结果仅用于地图展示。

打开同目录的 `index.html`，搜线路或车站。浏览器首次访问需要联网，等基础文件保存后可断网重开。Mac 和 iOS 原生版从侧栏「数据 → 全国铁路离线包」进入。Android 使用随应用提供的网页界面。

目录、站点索引和简化轨迹随包提供。选择「下载细轨」可保存全国或一个地理分区；各区按地图网格划分，不是省界。放大到 Z9 开始读本机细轨，Z12 起也画站场股道。下载逐片检查长度及 SHA-256，全部成功才切换已安装记录。中断后可重试，已校验的分片可以复用。OSM 几何是 WGS84；没有卫星瓦片、商业底图或乘客资料。

## 覆盖范围

数据来自 HOT 的中国铁路提取及 OSM 铁路关系。只把有名称和轨道证据的铁路编入简图；同名但相隔较远的走廊拆成不同条目。无名轨道可以出现在细轨中。高铁、普铁、支线、联络线、工业及货运铁路在同一目录，分类只用已有标签和名称。没有明确用途的归「其他铁路」。公开地图快照不能证明某天开行、允许乘客上下车或某区间的营业里程。提取范围及跨境端点以源快照为准，不据分片边界统计行政区覆盖率。

站点必须是对应具名铁路关系的成员，且位置与该走廊相符。铁路关系成员可能只列部分站所，也不总按行车次序排列。未核实顺序的列表标作「关系收录的站所」，无证据时只显示轨迹。简图保留真实轨道间的断口；不采用首尾直线、不因同名连接远处线路。应用原有的有序站表仍可单独使用。

甘泉线使用 [OSM 关系 7951311](https://www.openstreetmap.org/relation/7951311) 的轨道成员。正向从万水泉南二场到[甘其毛都站](https://www.openstreetmap.org/node/4072951317)，包含中间的特默特站（节点 4072951316）。关系最后另列的万水泉南站在包头一端，单列为接轨站。站名按本包来源展示，未给出营业里程。

「下载细轨 → 另行下载」分别列出城市轨道简图、已有的站台与站区轮廓、按日期分版的历史车次。每个文件的大小、SHA-256 和来源在 `extras.json` 中。详细地铁图仍按城市更新；站区包只覆盖有数据的地区，不表示全国每个车站都有轮廓。车次快照从 CRTransfer 上游下载，在主地图「按日期查车次 → 选本地 rdat.json」中读取，不随本包分发，也不适用本包的 ODbL 声明。

## 来源与许可

数据库与几何：**© OpenStreetMap contributors，按 [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/) 分发**。详见 [OSM 版权与署名](https://www.openstreetmap.org/copyright)。可以下载、修改并在该许可的条件下再分发数据库。应用代码与数据库许可分开。

- 轨道：[HOT / HDX China Railways](https://data.humdata.org/dataset/hotosm_chn_railways)，几何快照 2026-10-09。标签与站线关系来自 [QLever 的 OSM 索引](https://qlever.dev/osm-planet)，站点成员读取于 2026-12-13。两者日期不是同一概念。
- `catalog.json`：版本、线路 ID、类型、边界、分片和站名索引。`coarse.json`：全国简图。`shape-*.json`：逐线高亮，坐标以经度、纬度顺序差分，精度 `1e-5` 度。`pins.json` 以 OSM 节点 ID 区分同名站。
- `packs.json`：覆盖网格、所在分区、文件路径、字节数及 SHA-256。分片路径相对于项目的 `Web/`。可用清单直接下载机器可读数据库，不依赖应用或第三方账号。
- 构建入口：`python3 -B Scripts/build-cn-rail-pack.py`。使用项目已存的 OSM 轨道和冻结的直接关系成员即可断网重建；`--refresh-members` 是显式的联网更新。生成过程包含跨片 way 去重、去除明确的城轨及非本包用途、保留断口的折线简化；不从其他地图抄录站点。本站不重新许可运营单位或第三方目录。
