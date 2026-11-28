# 铁路明信片的纸票字段

在「铁路明信片 → 票面字段」搜索席别。名称、简称、拼音和客票系统席别代码都可以使用。输入 `YW` 可找到硬卧，输入 `D` 可找到优选一等座，输入「天山号」可找到该车的四种房型。点击结果后，车票和文字二维码会使用选中的全名。遇到目录以外的历史票面，可以按原票手填。

`Sources/RailwayAtlas/Resources/ticket-seats.json` 是网页和原生端共用的目录。每项依次记录分组、票面印字、座铺选择方式和搜索词。`ticket-seat-codes.json` 记录代码，用精确匹配优先选择对应席别。目录覆盖 12306 公开查询页和公共脚本中的席别，另收录历史票名、卧代座和旅游列车房型。目录列出可用于制票的名称，具体车次销售的席别以当次公布的票价表为准。

- [12306 余票查询](https://kyfw.12306.cn/otn/leftTicket/init)及其[公开席别映射](https://kyfw.12306.cn/otn/resources/merged/common_js.js)（`allotnSeatTypes`）。
- 商旅订单中使用的一等双软、二等双软和卧代座等旧称见[航旅管家开放平台的座席明细](https://www.hwtrip.com/developer/next/traffic/train-order.html)。
- [新疆交通运输厅公布的天山号车厢设置](https://jtyst.xinjiang.gov.cn/xjjtysj/mtkjt/202606/cb8615d20b134db08d2fc842f7be5b83.shtml)。
- [铁路客运电子发票公告](https://www.12306.cn/mormhweb/zxdt/202410/t20241023_43048.html)。2025 年 10 月 1 日过渡期结束时的例外见[国铁集团答复](https://www.xinhuanet.com/government/20250909/2cdfbd11e2f54395be9d217f83c728a4/c.html)。

历史纸票的第五、六行由票种决定。车票的购票标记可以多选，上下票号可联动或分别录入。打印站、窗口及四位购票日期码由制作者照原票填写。二维码只收录对外显示的字段，证件号先脱敏。经典说明默认采用「买票请到12306 发货请到95306」「中国铁路祝您旅途愉快」。

字体编辑在设置中。网页入口是「铁路明信片 · 纸票字体」，原生入口是「界面 → 铁路明信片 · 纸票字体」。普通数字和车次数字各有十个轮廓，修改与恢复只作用于当前字形。字体来源和许可见 `Web/licenses/TICKET-FONTS.txt`。

更新目录后运行 `python3 Scripts/build-ticket-resources.py`，再运行 `python3 Scripts/build-ticket-resources.py --check` 检查网页与原生资源是否一致。
