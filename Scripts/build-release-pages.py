"""Render the release page, offline handbook and platform index from checked-in data. No network."""
import argparse
from datetime import datetime, timedelta, timezone
from html import escape
import json
from pathlib import Path
import re
from urllib.parse import quote

ROOT=Path(__file__).resolve().parents[1]
WEB=ROOT/"Web"
esc=lambda s:escape(str(s),quote=True)
def link(url,text,cls=""):
    return f'<a href="{esc(url)}"'+(f' class="{cls}"' if cls else "")+f'>{esc(text)}</a>'
def anchors(items):
    return "".join(link(u,l) for u,l in items)
def page(title,body,active,js=""):
    nav=[("../index.html","返回地图"),("../release/index.html","发布与下载"),("../guide/index.html","使用手册"),("../guide/features.html","平台功能对照")]
    menu="".join(f'<a href="{u}"'+(' aria-current="page"' if t==active else "")+f'>{t}</a>' for u,t in nav)
    return f'''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark"><meta name="referrer" content="no-referrer"><title>{esc(title)} · 铁道漫游</title>
<link rel="stylesheet" href="../guide/reader.css">{js}</head>
<body><a class="skip" href="#main">跳到正文</a><header class="mast"><span class="brand">铁道漫游</span><nav aria-label="网站导航">{menu}</nav></header>
<main id="main">{body}</main><footer>{link("../release/index.html#sources","数据来源、许可与反馈")} · {link("#main","回到页首")}</footer></body></html>
'''

ROLES={
    "mac":("Mac 原生版","支持 Apple 芯片和 Intel。解压后打开应用。此包未获 Apple 公证。"),
    "macweb":("Mac 便携版","macOS-universal · 浏览器界面。解压整个 ZIP，运行“打开铁道漫游.command”。"),
    "win-x64":("Windows x64","Intel / AMD 的 x64 设备。解压整个目录，运行 Railway-Atlas.exe。"),
    "win-arm":("Windows arm64","Windows on Arm 设备。解压整个目录，运行 Railway-Atlas.exe。"),
    "android":("Android APK","Android 8 及以上。在文件管理器打开 APK；覆盖升级须沿用同一签名。"),
    "ios":("iPhone / iPad IPA","iOS / iPadOS 17 及以上。供自行重签安装，不是 TestFlight 邀请。"),
    "pwa":("网页 / PWA 离线包","适合自行部署；在线地图不用下载。请用 HTTPS 或回环地址打开。"),
    "archive":("iOS 开发者归档","xcarchive 用于开发者导出或签名，不能直接安装到手机。"),
    "points":("12306 积分助手","支持桌面 Edge、Chrome 和 Chromium，可导出 CSV。座位和铺位不能自动填写。"),
    "sums":("校验清单","发行附件的 SHA256SUMS.txt；也可展开各下载项核对 GitHub 给出的 SHA-256。")}

def render():
    guide=json.loads((ROOT/"Sources/RailwayAtlas/Resources/atlas-guide.json").read_bytes())
    cat=json.loads((WEB/"release/catalog.json").read_bytes())
    candidate=guide["candidate"]; platforms=guide["platforms"]
    public = candidate["public"] is True
    if (candidate["channel"]!=("稳定版" if public else "候选版") or
        candidate["version"]!=(ROOT/"Mobile/VERSION").read_text().strip() or
        candidate["build"]!=(ROOT/"Mobile/IOS_BUILD").read_text().strip()):
        raise ValueError("Candidate identity and build files disagree")
    expected={"mac","ios","ipad","android","windows","macweb","web"}
    if len(platforms)!=len(expected) or {p["id"] for p in platforms}!=expected:
        raise ValueError("Missing or duplicated platform")
    labels={"candidate":"构建 "+candidate["build"],"local":"本地试用","not-built":"尚无本版安装包"}
    paths={p["id"]:f'../guide/features.html?platform={p["id"]}#candidate-{p["id"]}' for p in platforms}
    short=f'{candidate["version"]} {candidate["channel"]}'
    status_text = f"{short} · 构建 {candidate['build']}" if public else f"{short} 尚未公开发布。"
    downloads_text = "官网发布页列出已核对的附件和校验值。" if public else "下方列出上一版稳定下载。"
    platform_text = "真机、模拟器与离线包核验状态见本版发行说明。" if public else "本地试用包没有上架。"
    platform_links="".join(link(paths[p["id"]],p["name"]) for p in platforms)
    summaries=[]
    for p in platforms:
        status=labels[p["availability"]]
        summaries.append(f'<article class="asset" id="candidate-{p["id"]}" data-for="{p["id"]}"><h3>{esc(p["name"])} · {status}</h3><p>{esc(p["package"])}</p><p>{esc(p["checked"])}</p></article>')
    if cat["repo"]!="WonGary/railway-atlas": raise ValueError("Unexpected repository")
    repo="https://github.com/"+cat["repo"]; rel=cat["release"]
    tag=quote(rel["tag"],safe=""); permalink=repo+"/releases/tag/"+tag
    archive=repo+"/blob/"+quote(rel["commit"],safe="")+"/"; assets={a["role"]:a for a in rel["assets"]}
    assert set(assets)==ROLES.keys() and len(assets)==len(rel["assets"])
    assert re.fullmatch("[0-9a-f]{40}",rel["commit"])
    ts=datetime.fromisoformat(rel["published"].replace("Z","+00:00")).astimezone(timezone(timedelta(hours=8))).date().isoformat()
    download=repo+"/releases/download/"+tag+"/"
    # A package cannot embed the digest of its own final archive.
    bundled = public and rel["tag"] != f'web-v{candidate["version"]}-build{candidate["build"]}'
    if bundled:
        permalink=repo+f'/releases/tag/web-v{candidate["version"]}-build{candidate["build"]}'
        download=permalink+"/download/"
        archive=repo+"/blob/main/"
        rel["title"]=short+" · 构建 "+candidate["build"]
        ts=candidate["asOf"]
    def asset(k):
        if bundled:
            title,notes=ROLES[k]
            return f'<article class="asset" id="pkg-{k}" data-role="{k}"><h3>{link(permalink,title)}</h3><p>{esc(notes)}</p></article>'
        a=assets[k]; title,notes=ROLES[k]; name=a["file"]; size=a["bytes"]; digest=a["sha256"]
        if not re.fullmatch(r"[\w.-]+",name,re.ASCII) or not re.fullmatch("[0-9a-f]{64}",digest) or not isinstance(size,int) or size<=0: raise ValueError(name)
        size_label=f"{size/1048576:.1f} MiB" if size>=1048576 else f"{size:,} B"
        return f'''<article class="asset" id="pkg-{k}" data-role="{k}"><h3>{link(download+quote(name),title)}</h3><p>{esc(notes)}</p>
<details><summary>文件名与校验值 · {size_label}</summary><code>{esc(name)}</code><p>SHA-256<br><code class="hash">{digest}</code></p></details></article>'''
    release=f'''<div class="intro"><p class="eyebrow">铁路与城市轨道地图</p><h1>从一座车站，看整条线路。</h1><p>查铁路、地铁和站区细节，按日期找车次，把坐过的区间留在铁路护照里。</p>
<div class="actions">{link("../index.html","打开地图","primary")}{link("../index.html#datedTimetable","按日期查车次")}{link("../ticket/index.html","制作纪念票")}</div></div>
<section id="versions"><h2>选哪个版本？</h2><p class="notice"><strong>{esc(status_text)}</strong> {esc(downloads_text)}</p>
<p>{link("#downloads","跳到全平台下载")} · {link("../guide/points.html","积分助手安装说明")} · {link("https://mindresort.github.io/#rail","MindResort 个人主页")}</p><nav class="platform-links" aria-label="按平台查看">{platform_links}</nav>
<p>{link(permalink,"查看 "+rel["title"]+" 发行说明")} · {link(repo+"/releases","其他已发布版本与更新记录")}</p></section>
<section id="downloads"><h2>下载 {esc(rel["title"])}</h2><p>{("构建于" if bundled else "发布于")} {ts}。不想安装时直接打开地图。已经有行程的用户请先看{link("../guide/index.html#backup","备份与恢复")}。</p>
<div class="assets">{"".join(asset(k) for k in ["mac","macweb","win-x64","win-arm","android","ios","pwa"])}</div></section>
<section id="tools"><h2>工具与开发者文件</h2><div class="assets">{"".join(asset(k) for k in ["points","archive","sums"])}</div>
<p>{link(archive+"BrowserExtensions/12306-points/README.md","安装和使用积分助手")} · {link(archive+"Mobile/README.md","开发者签名说明")} · {link(permalink,"在线校验清单") if bundled else link("catalog.json","机器可读的发行清单")}</p></section>
<section id="sources"><h2>数据、隐私与反馈</h2><p>铁路、城市轨道及站区几何主要来自 OpenStreetMap。各地覆盖和更新日期不同，排图不代表当天实际开行。</p>
<p>{link("../licenses/NOTICE.txt","地图资料署名")} · {link("../licenses/components.txt","软件与数据许可")} · {link("../guide/index.html#privacy","联网与本地资料说明")}</p>
<p>报告缺站、坐标偏移或安装问题，请附平台、版本、线路或站名和复现步骤；不用上传个人护照、完整车票或密钥。
{link(repo+"/issues","打开 GitHub 反馈区")} · {link(repo,"查看源码")}</p></section>'''
    topics=guide["topics"]; features=guide["features"]
    assert len({t["id"] for t in topics})==len(topics) and len({f["id"] for f in features})==len(features)
    actions={"lines":[("../index.html","返回地图查线路")],"trains":[("../index.html#datedTimetable","打开按日期查车次")],
             "passport":[("../release/index.html#pkg-points","获取积分助手")],"backup":[("../guide/features.html","核对两个平台支持的备份格式")],
             "cards":[("../ticket/index.html","打开纪念票制作页")],"download":[("features.html#candidate","查看本版各平台状态"),("../release/index.html#downloads","下载已公开的 "+rel["title"])],
             "privacy":[("../release/index.html#sources","查看署名、许可与反馈")]}
    sections=[]
    for t in topics:
        assert re.fullmatch("[a-z-]+",t["id"])
        links=actions.get(t["id"],[])
        sections.append(f'<section id="{t["id"]}"><h2>{esc(t["title"])}</h2><ol>'+''.join(f'<li>{esc(s)}</li>' for s in t["steps"])+
                        '</ol>'+('<p class="actions">'+anchors(links)+'</p>' if links else '')+'</section>')
    manual=f'''<p class="eyebrow">{esc(guide["edition"])} · 离线手册</p><h1>铁道漫游使用手册</h1>
<p>本手册对应 {esc(short)}。安装前请看{link("features.html#candidate","自己平台的版本和 build")}；公开下载见{link("../release/index.html#downloads","发行附件")}。</p>
<nav class="contents" aria-label="手册目录">{anchors([("#"+t["id"],t["title"]) for t in topics])}</nav>'''+''.join(sections)
    manual=manual.replace('</nav>', '<a href="#credits">地图来源与版权</a></nav>',1)
    manual+='''<section id="credits"><h2>地图来源与版权</h2>
<p>铁路、站区及底图数据 · <a href="https://www.openstreetmap.org/copyright">© OpenStreetMap contributors</a> · <a href="https://opendatacommons.org/licenses/odbl/1-0/">ODbL 1.0</a></p>
<p>卫星影像 · <a href="https://www.arcgis.com/home/item.html?id=10df2279f9684e4a9f6a7f08febac2a9">Esri, Vantor, Earthstar Geographics, and the GIS User Community</a> · <a href="https://www.earthdata.nasa.gov/data/tools/gibs">NASA GIBS</a></p>
<p>卫星陆界 · 天地图 / <a href="https://dcxjegi.cn/portal/metadata/899cdd10-14f1-4cfa-8a97-c652f59e7b4e">干旱区生态与资源科学数据中心</a>（CC BY 4.0）。其他陆界参考 <a href="https://www.arcgis.com/home/item.html?id=ad0c649755114b3cb3be0091696129df">UN Map</a>，国名参考 <a href="https://unstats.un.org/unsd/methodology/m49/overview/?lang=zh">联合国 M49</a>。境外沿界行政区名参考 <a href="https://www.naturalearthdata.com/">Natural Earth</a>。藏南地名取自民政部六批公告。完整链接见来源说明。</p>
<p>底图与地名 · <a href="https://openfreemap.org/">OpenFreeMap</a> · <a href="https://openmaptiles.org/">© OpenMapTiles</a> · <a href="https://versatiles.org/">VersaTiles</a></p>
<p><a href="https://www.openrailwaymap.org/">OpenRailwayMap</a> · <a href="https://creativecommons.org/licenses/by-sa/2.0/">CC BY-SA 2.0</a> · <a href="../licenses/NOTICE.txt">完整来源说明</a></p></section>'''
    if candidate["version"]=="1.1.4" and candidate["build"]=="6":
        release=release.replace('<section id="versions">',"""<section id="changes"><h2>1.1.4（6）更新内容</h2>
<p>地图要素、车站发车表、线路详情和国际列车增加运营商标志。内置 918 张离线图形，支持 2,431 个名称及别名。网络和运营公司分别显示，没有匹配标志时保留原名。</p>
<p><a href="../licenses/operator-marks.json">标志来源与许可</a></p></section><section id="versions">""")
    if candidate["version"]=="1.1.4" and candidate["build"]=="5":
        release=release.replace('<section id="versions">',"""<section id="changes"><h2>1.1.4（5）更新内容</h2>
<ul><li>Mac、iPhone 和 iPad 新增 108 幅离线旅行插画，放大城市与车站名称，图层和要素面板增加图标。</li>
<li>国际列车换上中亚夜景。网页版地图右下角直接显示 OpenRailwayMap 与 OpenStreetMap 贡献者署名。</li>
<li>原生应用区分默认瓦片暂停与实际 HTTP 403，标出备用图源的缩放条件。全国城轨增量仍以已发布资料为准。</li></ul></section><section id="versions">""")
    if candidate["version"]=="1.1.4" and candidate["build"]=="3":
        release=release.replace('<section id="versions">',f"""<section id="changes"><h2>1.1.4（3）更新内容</h2>
<ul><li>点顶部列车图标或从车站页选线。重新设计站牌和跟车栏，修复取消跟车后的视角偏移。新增阿拉木图至塔什干等 10 条线路，覆盖六国 107 个车站。</li>
<li>按上车站、日期和下车站选择区间。只读取所选线路，网页还可提前离线保存。</li>
<li>支持查其他日期的计划，分别核对跨日和换钟。模拟位置不代表实际列车位置。</li></ul>
<p>{link("../guide/index.html#international","查看上车步骤和日期范围")} · {link(repo+"/blob/main/Web/station-directory/major/NOTICE.md","运营资料来源")}</p></section>
<section id="versions">""")
    if candidate["version"]=="1.1.4" and candidate["build"]=="1":
        release=release.replace('<section id="versions">',f"""<section id="changes"><h2>1.1.4（1）更新内容</h2>
<ul><li>从车站发车卡开始沿线旅行。法国、荷兰和本机导入的 Amtrak 班次可按运营日和停站顺序匹配轨迹。</li>
<li>补充跨午夜时刻和上车站区间。资料不足时说明原因，避免播放错误的车次或线路。</li>
<li>改进出发反馈和铁路护照票根的加载与重试。官网继续按地区加载法国、荷兰时刻表。</li></ul>
<p>{link(permalink,"完整更新日志")} · {link("../guide/index.html#trains","沿线旅行说明")} · {link(repo+"/blob/main/Web/station-directory/major/NOTICE.md","运营资料来源")}</p></section>
<section id="versions">""")
    if candidate["version"]=="1.1.3" and candidate["build"]=="1":
        release=release.replace('<section id="versions">',f"""<section id="changes"><h2>1.1.3（1）更新内容</h2>
<ul><li>点车站查运营商、线路、发车和当日状态。试搜 KGX、柏林、阿姆斯特丹中央站、东京和 NYP。</li>
<li>发车时间、目的地和运行状态分栏显示。长站名可以换行，站表按需读取，重复搜索和切换日期复用已有结果。</li>
<li>跟车沿前进方向加载卫星影像与地名。补充部分轨道限速和新马水界，修复路路通新编号的读取问题。</li></ul>
<p>{link(permalink,"完整更新日志")} · {link("../guide/index.html#stations","车站与运行信息")} · {link(repo+"/blob/main/Web/station-directory/major/NOTICE.md","数据来源")}</p></section>
<section id="versions">""")
    if candidate["version"]=="1.1.2" and candidate["build"]=="4":
        release=release.replace('<section id="versions">',f"""<section id="changes"><h2>1.1.2（4）更新内容</h2>
<ul><li>可按 OSM 关系编号查看全球线路剖面。输入 324092 试查荷兰 RS32，拖动滑块后可在地图定位。</li>
<li>新增五档界面尺寸和大字紧凑预设，问答、车站标注和卫星地名字号可单独调节。</li>
<li>卫星地图按视野补充边界细节。铁路优先显示已有轨迹，部分地区需依赖备用图源。</li></ul>
<p>{link(permalink,"完整更新日志")} · {link("../guide/index.html#lines","线路查询说明")}</p></section>
<section id="versions">""")
    if candidate["version"]=="1.1.2" and candidate["build"]=="3":
        release=release.replace('<section id="versions">',f"""<section id="changes"><h2>1.1.2（3）更新内容</h2>
<ul><li>在车站点开 V546 可以查看全程。修正 77 份排图中 78 处跨日到站时间。</li>
<li>Mac 可从应用菜单检查更新。全国铁路可只更新已保存地区的细轨，城轨概览按城市更新。</li>
<li>新增的每日自动更新默认关闭。启用后在线检查，保留原有离线资料。</li></ul>
<p>{link(permalink,"完整更新日志")} · {link("../guide/index.html#download","安装与更新说明")}</p></section>
<section id="versions">""")
    if tag in ("web-v1.1.4-build5","web-v1.1.4-build6") and not bundled:
        hint=f"""<section id="updates"><h2>从 1.1.4（3）升级</h2>
<p>先导出铁路护照备份。Mac 原生版可在应用菜单检查更新。便携版可在设置里更新网页资源。Android 可覆盖安装。iPhone 和 iPad 共用 IPA，请自行重签。</p>
<p>{link(download+"Railway-Atlas-1.1.4-Web-Update.zip","便携版增量包")} · {link(download+"desktop-update.json","桌面更新签名清单")} · {link(repo+"/releases/tag/web-v1.1.4-build3","上一正式版")}</p></section>"""
        if tag=="web-v1.1.4-build6":
            hint=hint.replace("1.1.4（3）","1.1.4（5）").replace("web-v1.1.4-build3","web-v1.1.4-build5")
        release=release.replace('<section id="tools">',hint+'<section id="tools">')
    elif tag=="web-v1.1.4-build3" and not bundled:
        hint=f"""<section id="updates"><h2>从 1.1.4（1）升级</h2>
<p>先导出铁路护照备份。Mac 原生版可在应用菜单检查更新。便携版可在设置里更新网页资源，如需向哈铁补查其他日期，请下载完整新版。Android 可覆盖安装。iPhone 和 iPad 共用 IPA，请自行重签。</p>
<p>{link(download+"Railway-Atlas-1.1.4-Web-Update.zip","便携版增量包")} · {link(download+"desktop-update.json","桌面更新签名清单")} · {link(repo+"/releases/tag/web-v1.1.4-build1","上一正式版")}</p></section>"""
        if tag=="web-v1.1.4-build6":
            hint=hint.replace("1.1.4（3）","1.1.4（5）").replace("web-v1.1.4-build3","web-v1.1.4-build5")
        release=release.replace('<section id="tools">',hint+'<section id="tools">')
    elif tag=="web-v1.1.4-build1" and not bundled:
        hint=f"""<section id="updates"><h2>从 1.1.3（1）升级</h2>
<p>请先备份铁路护照。Windows 和 Mac 便携版从设置检查更新，Mac 原生版可用应用菜单。Android 下载正式 APK 覆盖安装。iPhone 与 iPad 共用 IPA，需自行重签。</p>
<p>{link(download+"Railway-Atlas-1.1.4-Web-Update.zip","便携版增量包")} · {link(download+"desktop-update.json","桌面更新签名清单")} · {link(repo+"/releases/tag/web-v1.1.3-build1","保留的上一版")}</p></section>"""
        if tag=="web-v1.1.4-build6":
            hint=hint.replace("1.1.4（3）","1.1.4（5）").replace("web-v1.1.4-build3","web-v1.1.4-build5")
        release=release.replace('<section id="tools">',hint+'<section id="tools">')
    elif tag=="web-v1.1.3-build1" and not bundled:
        hint=f"""<section id="updates"><h2>从 1.1.2（4）升级</h2>
<p>请先备份铁路护照。Windows 和 Mac 便携版从设置检查更新，Mac 原生版可用应用菜单。Android 下载正式 APK 覆盖安装。iPhone 与 iPad 共用 IPA，需自行重签。</p>
<p>{link(download+"Railway-Atlas-1.1.3-Web-Update.zip","便携版增量包")} · {link(download+"desktop-update.json","桌面更新签名清单")} · {link(repo+"/releases/tag/web-v1.1.2-build4","保留的上一版")}</p></section>"""
        if tag=="web-v1.1.4-build6":
            hint=hint.replace("1.1.4（3）","1.1.4（5）").replace("web-v1.1.4-build3","web-v1.1.4-build5")
        release=release.replace('<section id="tools">',hint+'<section id="tools">')
    elif tag=="web-v1.1.2-build4" and not bundled:
        hint=f"""<section id="updates"><h2>从 1.1.2（3）升级</h2>
<p>更新前请先备份铁路护照。Windows 和 Mac 便携版在设置中检查更新。Mac 原生版可从应用菜单检查更新。Android 使用 APK 覆盖安装，iPhone 和 iPad 需自行重签。</p>
<p>{link(download+"Railway-Atlas-1.1.2-Web-Update.zip","便携版增量包")} · {link(download+"desktop-update.json","桌面更新签名清单")} · {link(repo+"/releases/tag/web-v1.1.2-build3","上一版")}</p></section>"""
        if tag=="web-v1.1.4-build6":
            hint=hint.replace("1.1.4（3）","1.1.4（5）").replace("web-v1.1.4-build3","web-v1.1.4-build5")
        release=release.replace('<section id="tools">',hint+'<section id="tools">')
    elif tag=="web-v1.1.2-build3" and not bundled:
        hint=f'''<section id="updates"><h2>从 1.1.2（2）升级</h2>
<p>Windows 和 Mac 便携版在设置中检查更新。Mac 原生版从旧版“设置 → 配置”更新，升级后可直接用“铁道漫游 → 检查更新…”。Android 请覆盖安装，iPhone 与 iPad 需自行重签。</p>
<p>{link(download+"Railway-Atlas-1.1.2-Web-Update.zip","便携版增量包")} · {link(download+"desktop-update.json","桌面更新签名清单")} · {link(repo+"/releases/tag/web-v1.1.2-build2","保留的上一版")}</p></section>'''
        if tag=="web-v1.1.4-build6":
            hint=hint.replace("1.1.4（3）","1.1.4（5）").replace("web-v1.1.4-build3","web-v1.1.4-build5")
        release=release.replace('<section id="tools">',hint+'<section id="tools">')
    elif tag=="web-v1.1.2-build2" and not bundled:
        overlay=link(download+"Railway-Atlas-1.1.2-Web-Update.zip","便携版增量包")
        signature=link(download+"desktop-update.json","桌面更新签名清单")
        hint=f'<section id="updates"><h2>从 1.1.2（1）更新</h2><p>Windows 和 Mac 便携版可在设置里检查更新，校验后重开。Mac 原生版在设置中获取完整应用。手机请下载新安装包。更新前请先备份护照。</p><p>{overlay} · {signature}</p></section>'
        if tag=="web-v1.1.4-build6":
            hint=hint.replace("1.1.4（3）","1.1.4（5）").replace("web-v1.1.4-build3","web-v1.1.4-build5")
        release=release.replace('<section id="tools">',hint+'<section id="tools">')
    elif tag=="web-v1.1.2-build1" and not bundled:
        update_url="https://github.com/WonGary/railway-atlas/releases/download/web-v1.1.2-build1/"
        overlay=link(update_url+"Railway-Atlas-1.1.2-Web-Update.zip","下载便携版增量包（约 934 KiB）")
        signature=link(update_url+"desktop-update.json","桌面签名清单")
        hint=f'<section id="updates"><h2>从 1.1.1 更新便携版</h2><p>{overlay} · {signature}</p><p>适用于 Windows 和 Mac 便携版 1.1.1（1）。退出启动器，备份护照，将增量包里的 Web 目录合并到原目录，只覆盖同名文件。请勿删除原目录。旧启动器没有自动更新功能，首次启用应用内更新请下载完整的 1.1.2 便携包。Mac 原生版使用原生安装包。</p></section>'
        if tag=="web-v1.1.4-build6":
            hint=hint.replace("1.1.4（3）","1.1.4（5）").replace("web-v1.1.4-build3","web-v1.1.4-build5")
        release=release.replace('<section id="tools">',hint+'<section id="tools">')
    choices='<option value="all">列出所有平台</option>'+''.join(f'<option value="{p["id"]}">{esc(p["name"])}</option>' for p in platforms)
    table=[]
    for f in features:
        assert f["topic"] in {t["id"] for t in topics}
        vals=f["values"]; groups={}
        for p in platforms:
            val=next((vals[k] for k in [p["id"],p["family"],"all"] if k in vals),None)
            assert val is not None, (f["id"],p["id"])
            groups.setdefault(val,[]).append(p)
        text=""
        for label,pgroup in groups.items():
            names="各平台" if len(pgroup)==len(platforms) else "、".join(p["name"] for p in pgroup)
            text+=f'<div data-for="{" ".join(p["id"] for p in pgroup)}"><dt>{esc(names)}</dt><dd>{esc(label)}</dd></div>'
        table.append(f'<section class="feature" id="feature-{f["id"]}"><h2>{link("index.html#"+f["topic"],f["name"])}</h2><dl>{text}</dl></section>')
    matrix=f'''<p class="eyebrow">{esc(guide["edition"])}</p><h1>平台功能对照</h1><p>这里说明不同版本的入口和限制。标为待验的项目还没有通过本版整包或真机测试。</p>
<label id="filterBox" hidden>只看我的平台 <select id="platform">{choices}</select></label><span id="filterStatus" role="status" aria-live="polite"></span>
<section id="candidate"><h2>本版各平台状态</h2><p>{esc(short)}，截至 {esc(candidate["asOf"])}。{esc(platform_text)} {link("../release/index.html#downloads","查看公开下载与 SHA-256")}。</p>
<div class="assets">{"".join(summaries)}</div></section>'''+''.join(table)
    return {WEB/"release/index.html":page("发布与下载",release,"发布与下载"),
            WEB/"guide/index.html":page("使用手册",manual,"使用手册"),
            WEB/"guide/features.html":page("平台功能对照",matrix,"平台功能对照",'<script defer src="filter.js"></script>')}

if __name__=="__main__":
    parser=argparse.ArgumentParser();parser.add_argument("--check",action="store_true");args=parser.parse_args()
    for p,s in render().items():
        if args.check:
            if p.read_text()!=s:raise SystemExit(f"Stale page: {p.name}")
        else:p.write_text(s)
    print("OK 3 static pages; offline source and release manifest verified")
