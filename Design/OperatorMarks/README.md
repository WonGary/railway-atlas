# 铁道漫游 · 运营商标志库

按线路网络、公司及品牌分开识别。要素标题优先显示所属系统，运营方字段保留数据里的公司全称。例子是北京地铁 1 号线与 4 号线，二者同属北京地铁，后者由京港地铁运营。缺少公司标志时仍显示公司名称。不会用线路所属城市、线路编号或相似子串为公司猜标志。

[标志目录](catalog.json) · [独立 PNG](logos) · [图册页面](gallery.html) · [构建工具](../../Scripts/build-operator-marks.py) · [原生匹配](../../Sources/RailwayAtlas/Views/OperatorMarks.swift) · [网页匹配](../../Web/operator-marks.js)

## 查看和维护

在项目根目录运行以下命令。用浏览器打开 http://127.0.0.1:8080/Design/OperatorMarks/gallery.html 后可按地区、公司和常用别名搜索。浏览器只会在点开来源链接时访问第三方站点。

```sh
python3 -m http.server 8080 --bind 127.0.0.1
```

[世界轨道图册](world.html) · [城市、系统和机构索引](world.json) · [离线一致性检查](check-world.cjs)

目录收录 1,237 项图形记录，使用 101 个地区或跨国分组代码。公开包随附 918 张小图，其余 319 项保留名称、摘要和出处。只有附图的别名会进入该版本的客户端。例子是南昌地铁 3 号线，两个方向的网络都为南昌地铁，运营方为南昌中铁穗城轨道交通建设运营有限公司。CRSR 截图的再分发许可尚未核实，公开包保留文字和索引。

图册按原表分组。同一系统可以服务多座城市，原表也会重复列出同一运营方。全球地铁表取第一个系统表的 235 行，包含 215 个国家或地区与城市标签组合。各行可以关联公司、共用标识或子网，图标数量不能用来推算城市数。电车与轻轨表去掉伊斯坦布尔的跨表重复引用，保留 484 行。缺图不会自动补成当地地铁标志。

日本都市圈表采用历史统计口径。铁路网按国家和地区列出机构示例，铁路机构资料包含历史、货运及基础设施单位。网站和地图均无法仅凭这些记录判断某日是否有车。应用线路来自 2026-11-25 的现有快照，方向分列。显示和查询不更改运营关系或发车数据。

各表使用的维基百科修订链接保存在 `world.json` 的 `sources` 中。选摘、翻译、归类及补充关联后的维基百科表格内容按 [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) 提供，作者见各原表的历史记录。应用线路部分来自 [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright)，按 ODbL 提供。Wikidata 图形线索来自 [Q249556](https://www.wikidata.org/wiki/Q249556) 的 P154 字段，结构化数据按 CC0 提供。每张图片的条款另见目录。

## 更新和检查

1. 在目录里增加稳定的英数字 ID、地区代码、类别、别名、出处和使用条件。首个别名是图册标题。保留公司和系统的区别，不将承运商缩写与同名城市、子公司混用。
2. 为确有依据的图形提供透明或浅色底 PNG，更新其 SHA-256。文件以 ID 命名。仅有出处或来源标注“合理使用”的记录保留为 `included: false`。审核时要考虑图形许可和商标权。
3. 执行下列命令生成两个客户端相同的离线资源，并用真实区域快照与站牌资料检查命中情况。新增图形时无需改变应用代码。

```sh
python3 -B Scripts/build-operator-marks.py
python3 -B Scripts/build-operator-marks.py --check --audit /tmp/railway-operator-coverage.json
node Design/OperatorMarks/check.cjs
node Design/OperatorMarks/check-world.cjs
```

默认构建只选用公开分支中随附的图形。持有全量审阅素材时，可在本地运行构建工具并加 `--full`。缺失任何一张图、文件摘要不符及别名冲突都会停止生成。勿将本地审阅输出直接覆盖公开包。

## 来源和适用范围

每项记录的 `reference` 指向介绍或品牌页面，`source` 指向图形或发布页。维基媒体条目另附 `filePage`。图片按图标所需尺寸裁边、取标志部分、缩放或转为 PNG。JR 西日本和四国以 JR 集团标志为基础，按各家公司官网图形配色。带有 `attribution` 和 `licenseURL` 的项目保留来源署名和许可，同方式共享的图形继续按相应条款提供。参见 [Simple Icons CC0](CC0.md) 及 [Metro Icons Unlicense](UNLICENSE.txt)。

图形和商标权利归原权利人。这里仅用来识别运营主体与交通网络。仓库代码许可不自动适用于第三方资源。来源页标注不构成运营方背书或注册商标授权。运营方名称与网络归属来自应用已有数据，不能据此判断当天服务状态。
