# 铁道漫游 Railway Atlas

**1.1.4 stable · build 3**　[使用手册](Web/guide/index.html) · [平台区别](Web/guide/features.html) · [稳定版下载](https://github.com/WonGary/railway-atlas/releases/latest)

在「国际列车 · 选线旅行」查阿拉木图、塔什干、比什凯克等 107 个车站。先选上车日期和区间，再加载所选线路。可从车站补查另一天的计划，离线时仍可查看已保存的计划。详见[六国线路、日期和核验方法](Scripts/rail-corridors/README.md)。

从法国、荷兰和已导入的 Amtrak 站牌选择「从本站开始沿线旅行」。应用核对运营日、到发时刻和上车站之后的连续轨道。线路有歧义、缺轨或时刻不全时，原有车次继续保留。地图上的列车按时刻表模拟。

在「车站」搜柏林、KGX、巴黎里昂站、阿姆斯特丹中央站、东京或 NYP。点开「本站线路、运营商和发车」后，可按当地日期和来源查看班次。法国、荷兰的计划与当日更新分开显示。美国计划表由用户在本机下载或导入。详见[运营资料说明](Web/station-directory/major/NOTICE.md)。

在「图层 → 底图与站点」选择「卫星与地名」，可勾选「优先显示中文地名」。没有中文名的地方保留原名。铁路站名仍可单独设置。

地图来源与版权收在「设置 → 使用手册」中。切换卫星影像和地名时，主地图不再插入多列署名栏。

地图问答默认逐段显示回答。GPT、Claude、DeepSeek 和豆包共用等待与整体超时设置，默认分别为 600 秒和 1800 秒。中转服务仅返回完整 JSON 时可关闭流式输出。失败后可用原问题与引用重新发送，服务商可能按新请求收费。

网页、Android 和桌面便携版可以从顶部搜索车站。桌面按 ⌘K 或 Ctrl+K 搜索，用左右键切换面板。原生地图按站名实际宽度避让，离线地图会尝试在站点两侧排字。铁路护照保留核实区间与推算走向的区别，参考轨迹使用虚线。

铁道漫游是一张可以点开线路和车站的地图。你可以按速度和用途筛选铁路，单独显示某条地铁，查换乘和站表，也可以收藏要素或向地图助手提问。

## 给朋友的最短用法

[打开地图](https://wongary.github.io/railway-atlas/) ｜ [下载 Android、Windows、Mac 和 iOS 归档](https://github.com/WonGary/railway-atlas/releases/latest)

打开[按日期查车次](https://wongary.github.io/railway-atlas/#datedTimetable)，输入始发日和车次即可查整趟停站。Mac 还能按途中上车日和站名查跨夜列车。历史排图和 CRTransfer 快照分别标明日期；同号车改线后可以对照两份时刻。详见[资料范围](Portable/PASSPORT-LOCAL.md#按日期查车次)。[纪念纸票](Docs/paper-tickets.md)的车次、日期座号与金额符号现在使用各自的字形。

只想做一张车票时，直接打开[铁路纪念票](https://wongary.github.io/railway-atlas/ticket/)。填好区间、车次和日期就能下载 PNG，也可导出原票尺寸或 A4 的 PDF。连续制票可点「收藏并制下一张」，上票号会加一。主站和独立页共用这个浏览器保存的明信片合集。

要把自己的乘车记录带进铁路护照，可用 [12306 积分助手（桌面 Edge 安装与用法）](BrowserExtensions/12306-points/README.md)。在官网手动展开明细，导出护照 CSV；网页版从「更多 → 护照 → 导入记录」打开，原生版从「铁路护照 → 真实乘车 → 导入票据」打开。**座位号、铺位不能自动填写**，可对照手机 12306 手填或留空。

放大到北京西站可以看到站房和各个站台，再到西直门看地铁站台和乘客通道。安卓手机可安装 APK，Windows 和 Mac 的便携包通过浏览器打开地图。iPhone 和 iPad 可直接打开网页版，也可由发布者签名后通过 TestFlight 试用原生版。[地图和离线资料](Web/README.md) · [手机安装与签名](Mobile/README.md)

网页不提供 API 额度，也不会把 Key 写入仓库。Key 只在当前页面内存中使用。服务商是否允许浏览器直连，取决于该服务的 CORS 和账号权限。

## 看看地图、纪念票和问答

![从红果站查看水红线，地图高亮已有轨迹，右侧列出站序](Docs/screenshots/rail-map.png)

从车站进入线路卡，可以对照站序和地图。图中的水红线有 19 个站所，18 个相邻区间中有 16 段可绘，另外两段标为待查。

![用虚构行程在纪念票编辑器预览北京西至南昌西的票面](Docs/screenshots/postcard.png)

纪念票编辑器可以改行程、座位和票价，预览后下载或收藏。图中使用示例记录，没有录入乘客身份信息。

<img src="Docs/screenshots/reply-reader.png" width="300" alt="移动宽度下全屏阅读问答，夜车比较分成两列，下方是可横向滚动的车次图">

问答的新阅读界面可以单独打开一条回答，表格分列，等宽线路图可以左右滑。上图来自本地候选的移动宽度网页版，不是已上架的 iPhone 截图。[1.0 发布前还要验什么](Docs/release-1.0-gates.md)

## SwiftUI 原生版

`0.9.0 (6) · r22`

宽屏护照可批量选行程生成明信片。合集支持单张或批量删除、多选导出 ZIP。同一路径的乘车足迹合并绘制，可按次数加深颜色。

各平台界面按极简规则整理：常用项在前，说明收进「?」，少用的选项折叠，分组标题行显示当前值。明信片可自动填入本人信息，拍票识别到的原票上票号、下票号直接沿用。铁路护照新增年度回顾，可导出年度卡片；实乘足迹可在可缩放的地图上查看。原生护照中缺少可核实轨迹的区段按车型和计价里程自动补全，地图上画虚线，可逐段改选。[补历史径路](Portable/PASSPORT-LOCAL.md#补历史径路)

「漫游」首先打开铁路护照。在「连续编辑」里逐行填写不同票价、席别、车厢、座铺位和票种，最后一次保存。可以先筛出缺票价的行程。原生版可导入纸票照片，核对识别结果后制作明信片；「收藏当前票面」会保留当前排版。网页合集支持 JSON 备份。

铁路护照可以逐票补价、改价，也可只看缺票价的记录。纪念票使用 Rail Specimen 0.6.1 排印车次、日期、发车时间、席位、票价和证件号。[护照补票价](Portable/PASSPORT-LOCAL.md#补票价) · [票面字体](Docs/paper-tickets.md)

点车站后，「询问 GPT」和「查看站区细节」并列在面板顶部，经由线路、途经车次可以分别收起。Mac 与 iPhone/iPad 原生版的铁路护照可从 CSV 导入车厢、座位、铺位及票价，也可先核对，再给已有行程补上空白字段。使用旧版护照的用户请先备份：首次保存会升级数据库。

选中线路后可以连续拖动、缩放，后到的轨道会补入高亮。网页版放大到街区尺度时只画详细轨道。

放大城市轨道时，已加载的详细轨道接替全国概览，延长段缺少详情时继续显示概览。地图来源和许可放在设置页底部。[城轨显示与地图署名](Web/RELEASE_NOTES_0.8.12.md)

点选地图线路或在车站右栏展开途经线路，可以突出线路和沿线站点。「恢复全图」取消高亮。护照和明信片按乘车区间取景，标注海岸和沿线城市。网页版可在「更多 → 区间图地理轮廓」导入本机轮廓文件，补上陆地国界与省界。

选中线路后保留原有线路色和分段限速色。模拟旅行、未标色的轨道与站点默认使用朱橙色，在「设置」的绘制选项中可更换。全国城市轨道概览支持手动增量更新，入口在「图层」。

沿线旅行可按车号和始发日期直接从安装包读取轨迹。护照与明信片按上下车站截取乘车区间。[车次路线与明信片](Web/RELEASE_NOTES_0.8.9.md)

点选国铁车站后，右栏可以查全线站所、里程和本站车次。展开车次可查全程到发时刻。本机导入的路路通库还可查列车经由的线路与线路所。[站表范围与来源](Web/RELEASE_NOTES_0.8.8.md) · [使用手册：查看全线](Web/guide/index.html#lines) · [开发版缺站查询与复测](Docs/线路缺站查询.md)

站区按地图位置加载，已有的出入口、站台和通道可离线查看。巴黎 Vavin 的四个出口都有编号，悉尼 Crows Nest 有站台轮廓。新加坡还收录陆路交通管理局公布的出口点。在线模式会查询当前站区的补充资料。只有位置或中心线记录的站台按点或线绘制。各地区资料的日期与来源见[站区索引](Web/data/world-stations/index.json)。

选中车站后点「查看站区细节」。Z14 开始显示站区轮廓，Z15 加上站厅和站台，Z16 显示通道、站台号和出入口。北京呼家楼的蓝色圆标写着 C1、C2，青岛站的「东进」「西进」对应东、西进站口。紫色圆标用「换」表示换乘通道，用「→B2」表示这段步道连到 B2 口。各项都可以在左侧「图层 → 底图与站点 → 站区细节」单独开关。

已验证：

- SwiftPM Release 构建和 `RailwayAtlasCheck` 核心回归。
- macOS 原生代码路径和 G337 本地沿线资料。
- 浏览器静态页面的本地资料加载、缩放时线路保持、G337 站点表和自定义 Chat Completions 请求构造。
- DeepSeek 与火山方舟的默认接口地址可在网页中直接替换和保存。预置模型名可改为账号实际提供的 Model ID 或 `ep-` 推理接入点 ID。

当前边界：

- iPhone 和 iPad 归档使用原生 SwiftUI / MapKit 工程。Android APK 随包附带网页地图与区域资料。
- macOS 包是本机临时签名，适合源码使用者和本机测试，未公证。
- 网页不保存 API Key。Claude、DeepSeek、豆包和自定义网关能否在浏览器使用，取决于端点的 CORS、模型权限和余额。
- G337 的轨道资料是随包的 OSM 派生快照，时刻是一次性样例，不是实时列车位置。

## 本机最小编译环境

macOS 原生版本只需要 Swift 6、macOS 14 SDK 和命令行工具。当前发布过程没有安装完整 Xcode、iOS SDK、Android SDK 或 Android Studio：

```bash
swift build -c release --product RailwayAtlas
swift run -c release RailwayAtlasCheck --assistant-regression
bash Scripts/build-macos.sh release
```

手机构建可使用仓库中的 GitHub Actions，本机只需下载成品。若选择本地编译，iOS 使用 Xcode，Android 使用 JDK、Gradle 与 Android SDK 命令行工具。Xcode 工程由 `Scripts/generate-xcode.mjs` 生成。

## 网页本地预览

```bash
python3 -m http.server 8080 --directory Web
```

然后访问 `http://127.0.0.1:8080`。GitHub Pages 直接发布 `Web/` 目录即可。

## 数据与许可

铁路几何、车站标签和城市轨道数据来自 OpenStreetMap 社区数据，按 ODbL 1.0 处理。随包资源保留各自来源和许可说明，详见 `Sources/RailwayAtlas/Resources/NOTICE.txt`、`Sources/RailwayCore/Resources/METRO-PALETTE-LICENCE.txt` 和 `Sources/RailwayCore/Resources/NATIONAL-METRO-LICENCE.txt`。

OpenRailwayMap、OpenFreeMap、OSM、Leaflet 以及中国铁路地图的来源和使用边界见资源说明与网页内链接。仓库没有内嵌 API Key、个人会话、地图账号或其他运行凭据。
