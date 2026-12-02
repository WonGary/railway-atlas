#!/bin/bash
# Double-click the delivered copy next to tools/railway-route-audit.
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
case $# in 0) ;; 2) [[ "$1" == --output-parent && "$2" == /* ]] || exit 2 ;; *) exit 2 ;; esac
if [[ $# == 2 ]]; then
    parent=$2
else
    parent="$HOME/Library/Application Support/RailwayAtlas/RouteAudits"
fi
data="$HOME/Library/Application Support/RailwayAtlas/Experiences/TimetableLibrary/lulutong.json"
app="$HOME/Applications/Railway Atlas.app"
for item in "$HOME/Applications/Railway Atlas Passport r11.app" "$HOME/Applications/Railway Atlas Passport r10.app" "$HOME/Applications/Railway Atlas Passport r9.app" "$HOME/Applications/Railway Atlas Passport r8.app" "$HOME/Applications/Railway Atlas Passport r7.app" "$HOME/Applications/Railway Atlas Passport r6.app" "$app" "$HOME/Applications/Railway Atlas Passport.app" "/Applications/Railway Atlas.app"; do
    if [[ -r "$item/Contents/Resources/station-directory/paths/index.json" ]]; then app="$item";break;fi
done
paths="$app/Contents/Resources/station-directory/paths"
checker="$here/tools/railway-route-audit"
if [[ -x "$here/tools/route-audit-r6" ]]; then checker="$here/tools/route-audit-r6"; fi
if [[ -x "$here/tools/route-audit-r7" ]]; then checker="$here/tools/route-audit-r7"; fi
if [[ -x "$here/tools/route-audit-r8" ]]; then checker="$here/tools/route-audit-r8"; fi
if [[ -x "$here/tools/route-audit-r10" ]]; then checker="$here/tools/route-audit-r10"; fi
if [[ -x "$here/tools/route-audit-r11" ]]; then checker="$here/tools/route-audit-r11"; fi
old="$HOME/Library/Application Support/Railway Atlas Development/路路通归档-20251219-c778bfc87751/lulutong.json"
if [[ ! -x "$checker" || ! -r "$paths/index.json" ]]; then
    echo '未找到自检工具或随包铁路地图。请保留旁边的 tools 目录，并确认已安装铁道漫游。' >&2; exit 1
fi
if [[ ! -r "$data" ]]; then
    echo '本机未找到路路通排图。打开铁道漫游同步路路通后，再运行此检查。' >&2; exit 1
fi
/usr/bin/codesign --verify --strict "$checker"
mkdir -p "$parent"
run=$(mktemp -d "$parent/$(date +%Y%m%d-%H%M%S)-XXXXXX")
echo "本次结果：$run"
echo '正在检查随包全国排图……'
"$checker" national "$paths" - - "$run/national.json"
echo '正在检查路路通……'
"$checker" lulu-all "$paths" "$data" - "$run/lulu.json"
if [[ ( "$checker" == */route-audit-r[678] || "$checker" == */route-audit-r1[01] ) && -r "$old" && ! -L "$old" ]]; then
    [[ "$(shasum -a 256 "$old" | cut -d' ' -f1)" == 8d03a81ad62548e5133a0e2cc0c7a9e5711ab3344c711db3cb21aa016cc285ff ]]
    echo '正在检查 2025-12-19 版路路通的有效服务……'
    "$checker" lulu-all "$paths" "$old" - "$run/lulu-20251219.json"
fi
{
    /bin/date '+%Y-%m-%d %H:%M:%S %Z'
    echo "地图包：${app##*/}；检查程序：${checker##*/}"
    echo
    echo "随包 GTFS $(plutil -extract edition raw "$run/national.json")：完整 $(plutil -extract counts.complete raw "$run/national.json") / $(plutil -extract rows raw "$run/national.json")"
    echo "路路通 $(plutil -extract edition raw "$run/lulu.json")：完整 $(plutil -extract counts.complete raw "$run/lulu.json") / $(plutil -extract services raw "$run/lulu.json")"
    if [[ -f "$run/lulu-20251219.json" ]]; then
        echo "历史路路通 2025-12-19：完整 $(plutil -extract counts.complete raw "$run/lulu-20251219.json") / $(plutil -extract services raw "$run/lulu-20251219.json")；另有 2 个有效期异常的源编号。"
    fi
    echo '每项排图取一个有效日检查始发至终到。各库有重叠，分母不相加。未匹配原因见各自的 JSON。'
} | tee "$run/结果.txt"
