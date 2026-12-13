# 中国铁路历年车次时刻档案

[按车次和日期查档](https://wongary.github.io/railway-atlas/data/train-history/) · [下载 SQLite](train-history.sqlite) · [大小和 SHA-256](manifest.json)

按**始发日**查询；车跨午夜时，到发时刻显示“+1 日”等。车次既可能改线，也可能换号。某日没有结果，只说明库里缺这一条。时刻和开行日历都不是列车实际运行记录，也不含乘客、订单、座席或个人护照。

| 来源 | 收录内容 | 日期和许可 |
| --- | --- | --- |
| [中国铁路 GTFS](https://github.com/wensimehrp/chinese-railway-gtfs) | 60 个可追溯下载的发布版。本库实际打入 **2026-11-24** 一版：11,569 个车次、108,375 条站次。 | 按 GTFS 日历和例外日期查询，不能用发布日期代替开行日。作者 wensimehrp 及项目贡献者，[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。本站将车次、日历和到发时刻从原包投影为 SQLite/JSON，未复制线路几何。 |
| 中文维基百科固定历史修订 | 34 个能辨认表头和行车方向的历史版本，65 张单方向时刻表；只取字面站表，不拿今天的模板回填旧版。 | 按原表标注的数据日索引，缺少该日期时用修订日，仅供对照。每条结果的 `edition.url` 链接到原修订，可查看贡献者历史。本站解析、规范站序与午夜时刻；该部分依 [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) 分享，保留原修订和原页许可说明。 |
| [RailLog 历史时刻](https://api.raillog.top/api/train-timetables/versions) | 193 个版号（2010-01-02 至 2026-12-12），每年都有版次。可从网页点查邻近版。 | 本项目未取得原始时刻库的再分发许可，**只存版次，不镜像停站表**。点上游链接才发送公共车次号和所选版号。 |

2010 年目前可在离线库查到的文献样本是 T97、T98、T99、T100。例如 **2010-11-29 的 T97**：北京西、郑州、武昌、长沙、广州东、九龙。这是文献修订日期，不证明当日实际开行。**2010 年以来各日、各车次尚无全国完整离线覆盖**。逐版是否装有站表请看 `manifest.json` 的 `packed`；`editions.json` 有条目不等于有某趟车的时刻。

离线库有四张表：`edition` 保存来源和权利，`service` 保存版次和车次，`stop` 保存依次排列的站名与分钟数（次日可大于 1,439）；`service_day` 保存 GTFS 开行日。文献不生成开行日。不同来源保留各自许可；项目的代码许可不改变上述数据许可。铁路实轨归另一个 [ODbL 数据包](../../station-directory/rail-offline/)，不写进此库。

在仓库根目录可核验公开文件：

```sh
python3 -B QA/check-public-train-history.py Web/data/train-history
```

重建时保留本目录冻结的 `editions.json` 和 `reference-calls.json`，从版次条目下载指定原包，再运行：

```sh
python3 -B Scripts/build-public-train-history.py --out Web/data/train-history build --feed gtfs-20261124-112841 /path/to/output_gtfs.zip
```

构建器在解析前核对原包长度和 SHA-256。网页按车次读取分片；SQLite 可直接用 `sqlite3 -readonly train-history.sqlite` 打开。
