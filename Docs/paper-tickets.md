# 铁路明信片的纸票字段

在「铁路明信片 → 票面字段」搜索席别。名称、简称、拼音和客票系统席别代码都可以使用。输入 `YW` 可找到硬卧，输入 `D` 可找到优选一等座，输入「天山号」可找到该车的四种房型。点击结果后，车票和文字二维码会使用选中的全名。遇到目录以外的历史票面，可以按原票手填。

`Sources/RailwayAtlas/Resources/ticket-seats.json` 是网页和原生端共用的目录。每项依次记录分组、票面印字、座铺选择方式和搜索词。`ticket-seat-codes.json` 记录代码，用精确匹配优先选择对应席别。目录覆盖 12306 公开查询页和公共脚本中的席别，另收录历史票名、卧代座和旅游列车房型。目录列出可用于制票的名称，具体车次销售的席别以当次公布的票价表为准。

- [12306 余票查询](https://kyfw.12306.cn/otn/leftTicket/init)及其[公开席别映射](https://kyfw.12306.cn/otn/resources/merged/common_js.js)（`allotnSeatTypes`）。
- 商旅订单中使用的一等双软、二等双软和卧代座等旧称见[航旅管家开放平台的座席明细](https://www.hwtrip.com/developer/next/traffic/train-order.html)。
- [新疆交通运输厅公布的天山号车厢设置](https://jtyst.xinjiang.gov.cn/xjjtysj/mtkjt/202606/cb8615d20b134db08d2fc842f7be5b83.shtml)。
- [铁路客运电子发票公告](https://www.12306.cn/mormhweb/zxdt/202410/t20241023_43048.html)。2025 年 10 月 1 日过渡期结束时的例外见[国铁集团答复](https://www.xinhuanet.com/government/20250909/2cdfbd11e2f54395be9d217f83c728a4/c.html)。

历史纸票的第五、六行由票种决定，购票标记可以多选。经典提示为「买票请到12306 发货请到95306」「中国铁路祝您旅途愉快」。

在「下票号组成」填写实际打印站名，即可离线查前五位。点击「使用乘车出发站」可带入出发站。遇到多个历史站码或未收录的站，可按旧票手填。`00000` 仅为未指定车站的占位值。随包站码取自 [Wikidata 的铁路 TMIS 站码](https://www.wikidata.org/wiki/Property:P1378)，采用 [CC0](https://www.wikidata.org/wiki/Wikidata:Copyright)。索引保留了同名站的所有候选编号，更新方法见 `Scripts/build-ticket-stations.py --help`。

第 6–10 位默认 `00010`，可修改。第 11–14 位使用发售日期的月日 `MMDD`，留空时暂用乘车日期，也可按旧票填写四位日期码。第 15 位起默认取上票号末七位，短票号取全部。例如陇南打印、10 月 15 日发售、上票号 `A000007`，下票号为 `45231000101015A000007`。也可使用完整上票号作后缀，或关闭联动手填下票号。票面文字二维码收录最终下票号和脱敏后的证件号。

字体编辑在设置中。网页入口是「铁路明信片 · 纸票字体」，原生入口是「界面 → 铁路明信片 · 纸票字体」。普通数字和车次数字各有十个轮廓，修改与恢复只作用于当前字形。字体来源和许可见 `Web/licenses/TICKET-FONTS.txt`。

默认用常规黑体排站名，小「站」字、日期单位和提示语用中宋。设备缺少对应字体时，使用随包的思源宋体和黑体子集。日期、时间、席位和票价分别设置字距。下票号使用窄排衬线数字。

更新目录后运行 `python3 Scripts/build-ticket-resources.py`，再运行 `python3 Scripts/build-ticket-resources.py --check` 检查网页与原生资源是否一致。
