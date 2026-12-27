# 国际列车 · 按日期选线旅行

铁道漫游 1.1.4（3）在六国的 107 座车站提供 31 个车次、10 条参考轨道。2026 年 12 月 26 日核对了 97 组车次与始发日（12 月 26 日至 2027 年 1 月 4 日），共 680 条有时刻的停站记录。其中 103 站可上车，按上车站、下车站、车次和日期区分，共 4,239 个区间选择。各车日期不同。第一批 47 组见 [schedule.json](schedule.json)，新增 50 组见 [来源摘要](dated-sources.json) 和 [逐日计划](../../Web/station-directory/major/corridors/plans.json)。每一组都另有当日站牌，未按周期推算其他运行日。

## 用户入口

- 网页可点顶部列车图标，或打开“车站 → 国际列车 · 选线旅行”，按国家、站名或车次筛选。Mac 在“探索 → 国际列车 · 选线旅行”。也可直接搜索站名，或在地图上点车站。车站开关、铁路图层和缩放级别仍控制标记显示，单独加载区域地图时不混入这些坐标。
- 选车后，站牌列出该站有资料的上车日期、发车和终到记录。展开经停表可改从另一站上车。终到站和区间截断处只可查看，不提供虚构的后续车次。
- 这批时刻使用来源所示的铁路时钟。播放器固定使用上车站的铁路时间。317Щ 从比什凯克 2 站至梅尔克按 UTC+6、从土西铁路站至伊列茨克 1 站按 UTC+5、从奥伦堡至莫斯科按 UTC+3。部分车站的铁路时钟和市区民用时间不同。换钟依据为相邻站牌到同一终点的剩余时长。
- 329Щ 采用杜尚别 1 站至阿特劳的 12 个有时刻车站。阿特劳 10:00 到、10:25 继续开车，应用在 10:00 结束模拟。后续区间未纳入。另外 95 组计划保留从始发到终到的有时刻停站。
- 参考轨道用于模拟。实际列车可能经过不同股道或改线。无时刻的边境记录保留在资料索引内，不推测旅客到发或停留，不把模拟自动写成真实护照。

- 网页开始模拟时会收起选线和站牌面板。播放栏默认显示下一站，点“详情”查看里程、速度和已用时间。关系编号查询仍在“车站 → 按 OSM 线路编号查找”。
- 独立试乘页的深色标牌代表起点和终点。橙色标出列车和已走过的区间，青色代表前方线路。缩小时优先显示当前站、下一站和主要经停站，点站点或放大可查看其余车站。

## 按需加载与补查

1. 打开菜单或车站时读取小型目录。目录把停站和时刻完全相同的已核对日期折叠保存，各日期仍有自己的来源证明。选好上下车站，点「从本站开始沿线旅行」才读取对应的轨道，校验长度、SHA-256、站序和连通性。反方向和途中上车复用同一线路。原始总轨迹仅用于脚本验证，不进入应用。网页在 Service Worker 就绪后保存读过的线路。首次断网前可在菜单里主动保存全部 10 条轨道，不会随之下载卫星图。
2. 「查其他上车日期」按照上车站的铁路时钟倒推要查的始发日，再用回包的实际停站时间核对上车日。原生端、新版 Windows 和 Mac 便携启动器以及 Android 经固定入口访问[始发站牌](https://bilet.railways.kz/sale/default/station/schedule)、对应车次的逐站详情和终点站牌。317Щ 另核对四处换钟站牌。不能确认方向、车号、日期或停站顺序时保持当前行程。应用切为仅缓存时停止联网补查。
3. 普通网页和不含新接口的旧启动器从同站重新获取 plans.json。上游站牌未允许普通网页跨站读取。此时可点原表查阅运营方公布的日期。补充包不参与网页首次安装；缺失时仍能读内置记录。包内的已核日期和手动联网所得计划都不代表当日开行、实时到发、余票或调度。额外计划只在本机缓存最近 64 项，重开会再次核对站序和对应的轨道版本。较旧的资料不能覆盖新资料。
4. 每次补查只查询选定的车次。来源未提供唯一班次时，不用「停运」表示没查到。遇拒绝、超时或资料变化时不自动循环重试，仍可手动选用已有日期。静态日期包的更新需要新的核对和发布，没有后台定时抓取。

## 增加新车次或新国家

1. 用始发站、日期和带字母的原车号定位班次，保存对应逐站详情与终到站牌。仅采用有实际记录的运行日。中途上车的日期按当地铁路时钟换算。遇到钟面倒退，应先核对两站剩余时间和铁路时区。无法确认的区段暂不加入。详情单独列出的无时刻边境点应进入 omitted。运营方只在具体车次有证据时填写。
2. 在 [schedule.json](schedule.json) 补入逐站记录。原始时间是每站站牌的 HH:mm，保留跨午夜停站。每条记录引用 boards 中的来源 URL、读取时间和原件摘要。相同车次的反向站表要独立读取。俄文 001Х 与 001Ь 具有不同身份，返程少停阿雷斯 1 站。
3. 在 [stations.json](stations.json) 映射原站名、中文和常用别名、OSM 节点与坐标。同城多终端须逐一匹配。不能凭城市中心或最近地铁站生成铁路站。新时区在 [build_catalog.py](build_catalog.py) 中注明依据，跨夏令时变化的日期需单独处理。
4. 新线路参考 [build_tracks.py](build_tracks.py) 的 CHAINS。按有依据的顺序指定沿线控制点，保留跨国所需的各国提取文件。加入控制点不改变停站。图搜索只使用连通的 railway=rail 线段和真实共点。不得用站间直线补断轨。长直线上的插值只在已经核实的同一原始边上进行。整个路径需通过逐边验证，缺段或异常绕行时保留错误。
5. 重建后核对 [ways.json](ways.json) 各段 OSM 标识、哈希、站序、跨午夜和途中上车。给新样例补一个独立时间基准和一个应当拒绝的反例。更新实际界面的检索说明和已核覆盖，避免把测试计数当作固定业务上限。

## 复验

在仓库根执行，Python 3.11 或以上，Node 20 或以上。常规检查不联网。

```sh
python3 -B Scripts/rail-corridors/build_catalog.py --check
node Scripts/rail-corridors/check.cjs
node Scripts/rail-corridors/check-dates.cjs
node Scripts/rail-corridors/browser.cjs
node Scripts/rail-corridors/check-interface.cjs
node Scripts/rail-corridors/load-browser.cjs
node Scripts/rail-corridors/load-benchmark.cjs
go test Portable/main.go Portable/update.go Portable/corridor_test.go Portable/update_test.go
node Scripts/check-major-rail.cjs
node Portable/check-international-journeys.cjs
node Portable/verify.mjs
node Scripts/generate-xcode.mjs --check
```

浏览器测试复用项目的 playwright-core 及 Edge。Mac 独立检查在测试应用中使用 `--ui-smoke <空目录> --corridor-check --corridor-views`，只在指定的空目录记录样例。需要网页和 Mac 的既有 86075、8121 验收时，另按原有入口准备法国 C13 夹具。

验证补充日期时，先保存合规取得的公开站牌、日期标题和逐站表，去掉无关字段。每个 .txt 对应一份含站码、日期、原件和提取表 SHA-256 的 .proof。调用 `node Scripts/rail-corridors/import-dates.cjs "$DATED" --check` 重放所选资料，再以 `python3 -B Scripts/rail-corridors/verify_dates.py "$DATED"` 通过 BeautifulSoup 与 IANA 时区独立核对。只在明确更新这批日期资料时才去掉 --check，随后重建 catalog.json。测试样例数字以所列快照为准。

若有同一日期原始资料，可运行以下较完整的检查。这里的 INPUT、RESULT、TABLES 均须指向本机目录，PREVIEW 为待验证 HTML 的路径。不要把当前上游版本当作历史版覆盖写入。站牌检查使用 BeautifulSoup，轨道复核另需 Shapely，预览生成还用 Pillow 和 NumPy。

```sh
python3 -B Scripts/rail-corridors/verify_timetables.py "$INPUT"
python3 -B Scripts/rail-corridors/build_tracks.py "$INPUT" --out "$RESULT"
cmp "$RESULT/tracks.json" Scripts/rail-corridors/tracks.json
cmp "$RESULT/ways.json" Scripts/rail-corridors/ways.json
python3 -B Scripts/rail-corridors/verify_sources.py "$INPUT"
node Scripts/rail-corridors/export.cjs "$TABLES"
python3 -B Scripts/rail-corridors/preview/render.py "$INPUT" "$PREVIEW"
node Scripts/rail-corridors/preview/check-page.cjs "$PREVIEW"
```

## 资料和许可

- [来源清单](sources.json)列出哈萨克斯坦、乌兹别克斯坦、吉尔吉斯斯坦、塔吉克斯坦、白俄罗斯和俄罗斯六份 HOT / HDX 铁路 GeoJSON，另含 QLever 空间查询和 OSM 节点证据。哈萨克斯坦、俄罗斯铁路底本分别来自 2026 年 10 月 12 日、18 日，其他四国来自 12 月 2–3 日。逐站运营日期应以时刻表为准。
- © [OpenStreetMap 贡献者](https://www.openstreetmap.org/copyright)，以上 OSM 衍生地理资料和线路数据库按 [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/) 提供。站台附近用连通的参考点，最大车站偏距约 196 米。俄罗斯两条轨道 970172160、970172163 的几何导出有一位小数差异，源记录核实共用 8977977554 后才对齐。多索尔站点投影限于已确认的单一轨道 289864638。库姆库尔干站的两侧路径使用同一站内点，站内换向仅作示意。
- 时刻与承运人事实来自哈铁公开页面，未随包分发购票网站、会话或个人资料。没有承运人证据的位置保留空白。历史快照只用于参考和验证。
- [离线预览](preview/)使用 [Natural Earth](https://www.naturalearthdata.com/) 地形阴影、水面及河流公开资料。边界沿用项目已有的天地图与 UN Map 概览，精度和限制见 [卫星地名说明](../satellite-detail.md)。全程距离为参考线长度，不用于计费或测界。
