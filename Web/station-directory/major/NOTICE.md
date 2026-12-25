# 车站时刻与运行信息

随包资料采集于 2026 年 12 月 24 日。日期按车站当地时间判断。班次数据、车站对照和轨道关系各有不同来源。站牌和 GTFS 计划不能用于售票或认定乘车经历。

- 法国采用 [交通数据门户](https://transport.data.gouv.fr/) 登记的 Réseau SNCF TGV, Intercités et TER 全国包，2026-12-23 版。GTFS 计划与 GTFS-RT 更新由 SNCF 提供，目录标为 ODbL。仅提取铁路服务、有效日、站组、经停和车次字段。对应的衍生数据 fr.json 按 [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/) 提供。实时更新对应 trip_id、运营日及确切停站，不用站名替代。
- 荷兰采用 [OVapi](https://gtfs.ovapi.nl/nl/) 2026-12-24 来源快照，2026-12-25 重新生成含到达时刻的版本。按 licenses.txt 使用 CC0 的时刻表部分，未使用 shapes 或票务字段。实时数据来自 trainUpdates.pb。站台为计划站台。
- 美国可在设备上按需读取 [Amtrak 官方 GTFS](https://content.amtrak.com/content/gtfs/GTFS.zip)，版本 20261223，限 agency_id=51、route_type=2。按每个 trip 的 shape_id 查计划轨迹，美国站码搜索初次提供 7 个 OSM 入口。波士顿南站为 OSM way/29742438，其余由随包节点取得。在本机导入后可以搜索该版计划表列出的其他铁路站点。计划几何不承诺当天走向。当前状态来自 [Amtraker](https://api-v3.amtraker.com/v3/trains)，按 Amtrak 车次号、本站代码和带日期的计划发车时刻核对。公开包未内置 Amtrak 计划表或 Amtraker 响应，计划资料只保存在使用者本机。
- 德国使用 [DBF](https://dbf.finalrewind.org/) 的 IRIS 站牌。每站每分钟最多一次，总量每分钟不超过十次。站码来自 [db-stations 5.0.2](https://github.com/derhuerst/db-stations) 及 DB Open Data。运营代码不推定为全程承运人。ISC 声明附后。
- 英国站点对照取自 [UK Railway Stations](https://github.com/davwheat/uk-railway-stations)，ODbL。相应站码、站名和坐标的衍生资料按 ODbL 1.0 提供。站牌按需读取 [National Rail](https://www.nationalrail.co.uk/live-trains/) 公开页面，核对 CRS 与生成时间。站牌仅覆盖返回的近期列车，UID 为内部运行标识。站码表不保证所有页面仍可访问。
- 日本使用 [JR 东日本时刻表](https://timetables.jreast.co.jp/) 的站表、方向和列车运行日历，以及 [JR 东海](https://traininfo.jr-central.co.jp/shinkansen/pc/en/index.html) 公开提供的东海道新干线站牌。JR 东日本的时刻资料基于交通新闻社《JR時刻表》。站名和线路信息归原发布方，现场更新不作离线归档。其他 JR 地区公告为导航链接，不能据此确认单车状态。
- 地图和现有站点节点由 [OpenStreetMap 贡献者](https://www.openstreetmap.org/copyright) 提供，ODbL。数据更新不能改变乘车记录。来源站码只在自身命名空间内有效，不作为 OSM 编号。日本跨线时刻及英国站牌等受浏览器跨域限制时，直接打开来源页。
- 联网展开站点可能将公开站点标识或地理查询范围发送给相应服务。离线模式读取已保存的计划及索引。时间表覆盖范围以每个文件 valid 为准。站牌状态为查询快照，换站或刷新时重新核对。
- 法国、荷兰和 Amtrak 的派生 `runs` 现在保留每个停站的到达秒数与运营方 IANA 时区，供统一的「从本站开始沿线旅行」入口还原跨午夜停站。旧版已导入的 Amtrak 资料若缺少到达时刻，需在本机重新获取。只有所选停站与连续轨迹匹配后才允许播放，不能据此推定当日实际运行路线。

## 国际列车沿线旅行

本版核对了 6 个国家、10 条参考轨道、107 个车站、31 个车次，共 97 组始发日期和车次。所列始发日在 2026 年 12 月 26 日至 2027 年 1 月 4 日之间，各车次覆盖不同。按日期补查时，应用仅提交公开的站码、运行日、车号和时刻，不向站牌发送护照、定位或个人信息。普通网页使用同站核对过的日期包。资料不足时保留原选择，不把未收录判作停运。

[哈铁客运站牌](https://bilet.railways.kz/sale/default/station/schedule)和对应的逐站详情提供车次、到发时间及部分承运信息。2026 年 12 月 26 日读取的计划样例只适用列出的运行日，未接入实时定位。阿拉木图与塔什干两个方向独立核对。317Щ 在土西铁路站和奥伦堡切换铁路时钟。329Щ 只展示杜尚别到阿特劳区间。

参考轨迹来自 © [OpenStreetMap 贡献者](https://www.openstreetmap.org/copyright)，经 HOT / HDX 和 QLever 获取。覆盖 [哈萨克斯坦](https://data.humdata.org/dataset/hotosm_kaz_railways)、[乌兹别克斯坦](https://data.humdata.org/dataset/hotosm_uzb_railways)、[吉尔吉斯斯坦](https://data.humdata.org/dataset/hotosm_kgz_railways)、[塔吉克斯坦](https://data.humdata.org/dataset/hotosm_tjk_railways)、[白俄罗斯](https://data.humdata.org/dataset/hotosm_blr_railways)和[俄罗斯](https://data.humdata.org/dataset/hotosm_rus_railways)。OSM 衍生地理数据库按 [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/) 提供。地图按停站顺序选取连通的参考走向，实际开行和径路以运营方为准。

## 本地补充新一版计划表

从上述发布方获取新的源包，以项目根为当前目录运行下列命令。可以只提供其中一个系统，其余保留已有资料。Amtrak 源包和离线转换结果仅供个人在发布目录外使用，不加入公开版本。脚本只生成独立候选目录，加载在用版本前须核对区域、日期、来源许可与同版测试。

    python3 Scripts/refresh-major-rail.py --as-of 2026-12-24 --fr /path/sncf.zip --us /path/amtrak.zip --nl /path/gtfs-nl.zip --out /path/next
    node Scripts/check-major-rail.cjs /path/next

下载来源及输入摘要见 sources.json。仅更新站码时，build-major-rail.py 的输入文件 dbdata 取自 db-stations 的 data.ndjson，gb 为英国站点 JSON，jp2 为 JR 东日本站表首页，jrcja 为 JR 东海的 common_ja.json。更新后用 build-major-station-index.py 重建 index.json。未设置后台更新任务。

## db-stations ISC

Copyright (c) 2022, Jannis R

Permission to use, copy, modify, and/or distribute this software for any purpose with or without fee is hereby granted, provided that the above copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
