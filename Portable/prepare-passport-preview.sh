#!/bin/bash
# Package a local, separately launchable candidate without changing the installed app.
# The signed release is the source of static map resources; all changes in this candidate
# are in the Swift executable and optional verified public calendar index.
set -euo pipefail
if [[ $# -lt 3 || $# -gt 9 ]]; then
    echo '用法：prepare-passport-preview.sh 已编译的RailwayAtlas 已安装的0.9.0.app 新的输出.app [公开历史日历.sqlite [全国经由对照.json [公开服务编号.sqlite [分期线路地图.json [铁路轮渡.json [石德线.json]]]]]]' >&2
    exit 2
fi
binary=$1
release=$2
preview=$3
calendar=${4:-}
tracks=${5:-}
keys=${6:-}
mapped=${7:-}
ferry=${8:-}
shide=${9:-}
local_edition=${RA_PASSPORT_LOCAL_EDITION:-}
modern=false
if [[ "$local_edition" == r11-partial-route || "$local_edition" == r12-shide || "$local_edition" == r13-station-overlap || "$local_edition" == r14-owner-review || "$local_edition" == r15-dated-lookup ]]; then modern=true; fi
if [[ "$local_edition" == r15-dated-lookup ]]; then
    query_index=${RA_TRAIN_LOOKUP_INDEX:?需要提供已校验的 CRTransfer 快照索引}
    [[ -f "$query_index" && ! -L "$query_index" && "$(shasum -a 256 "$query_index" | cut -d' ' -f1)" == a0dd33cedc05297ffc2a987e4a80e4351033f39192428ce3d99c71bbbfac71fe ]]
    [[ "$(sqlite3 -readonly "$query_index" 'pragma application_id; pragma user_version; pragma quick_check;')" == $'1380012881\n1\nok' ]]
fi
if [[ "$local_edition" == r12-shide || "$local_edition" == r13-station-overlap || "$local_edition" == r14-owner-review || "$local_edition" == r15-dated-lookup ]]; then
    [[ -f "$shide" && ! -L "$shide" && "$(shasum -a 256 "$shide" | cut -d' ' -f1)" == f053f54286a34313592290392770ff39ccca7271464fda212fc73b48f9c6e4c6 ]]
elif [[ -n "$shide" ]]; then exit 2
fi
if [[ "$local_edition" == r10-rail-ferry || "$modern" == true ]]; then
    [[ -f "$ferry" && ! -L "$ferry" && "$(shasum -a 256 "$ferry" | cut -d' ' -f1)" == 94dde020a7adfd411a92352fdd6206738727fa037fa6de934d3f98aa0a962524 ]]
elif [[ -n "$ferry" ]]; then exit 2
fi
if [[ "$local_edition" == r8-dated-map || "$local_edition" == r9-passenger-card || "$local_edition" == r10-rail-ferry || "$modern" == true ]]; then
    [[ -n "$keys" && -f "$mapped" && ! -L "$mapped" && "$(shasum -a 256 "$mapped" | cut -d' ' -f1)" == 0d847690c96912a8796f66c698064095bd0e3c5dd4fd0d58bcbf1b9bb0e20108 ]]
elif [[ -n "$mapped" ]]; then exit 2
fi
if [[ -n "$keys" ]]; then
    [[ ( "$local_edition" == r7-service-keys || "$local_edition" == r8-dated-map || "$local_edition" == r9-passenger-card || "$local_edition" == r10-rail-ferry || "$modern" == true ) && -n "$tracks" && -n "$calendar" && -f "$keys" && ! -L "$keys" ]]
    [[ "$(shasum -a 256 "$keys" | cut -d' ' -f1)" == c394a94e91d42dc3f3feb515976cec8903391aa7ad80475b680028111c45c609 ]]
    [[ "$(sqlite3 -readonly "$keys" 'pragma application_id; pragma user_version; pragma integrity_check;')" == $'1380012875\n1\nok' ]]
    [[ "$(sqlite3 -readonly "$keys" "select group_concat(name,',') from (select name from sqlite_schema where type='table' order by name);")" == marks,profile,run,witness ]]
elif [[ "${RA_PASSPORT_LOCAL_EDITION:-}" == r7-service-keys ]]; then exit 2
fi
if [[ -n "$tracks" ]]; then
    [[ -f "$tracks" && ! -L "$tracks" && "$(shasum -a 256 "$tracks" | cut -d' ' -f1)" = 21b240c6b6691b0c1776151b7d52e5853a7770f36d01499b0e843bba9b96008a ]]
fi
if [[ -n "$calendar" ]]; then
    [[ -f "$calendar" && ! -L "$calendar" ]]
    [[ "$(sqlite3 -readonly "$calendar" 'pragma application_id; pragma user_version;')" == $'1380012865\n2' ]]
    [[ "$(sqlite3 -readonly "$calendar" "select group_concat(name,',') from (select name from sqlite_schema where type='table' order by name);")" == fare,path_witness,patterns,public_meta,service ]]
    [[ "$(sqlite3 -readonly "$calendar" 'pragma integrity_check;')" == ok ]]
fi
[[ -x "$binary" && -d "$release/Contents/Resources/station-directory" && ! -e "$preview" && ! -L "$preview" ]]
[[ "$preview" = /*.app && "$preview" != "$release" ]]
info="$release/Contents/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$info")" = app.railwayatlas.mac ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$info")" = 0.9.0 && "$(plutil -extract CFBundleVersion raw "$info")" = 1 ]]
codesign --verify --deep --strict "$release"
if [[ "$modern" == true ]]; then
    cp -cR "$release" "$preview"
else
    ditto --norsrc --noextattr "$release" "$preview"
fi
info="$preview/Contents/Info.plist"
copy_input() {
    if [[ "$modern" == true ]]; then cp -c "$1" "$2"
    else cp "$1" "$2"; fi
}
copy_input "$binary" "$preview/Contents/MacOS/RailwayAtlas"
if [[ -n "$calendar" ]]; then
    copy_input "$calendar" "$preview/Contents/Resources/public-passenger-calendar.sqlite"
fi
if [[ -n "$tracks" ]]; then
    copy_input "$tracks" "$preview/Contents/Resources/passport-track-witnesses.json"
fi
if [[ -n "$keys" ]]; then copy_input "$keys" "$preview/Contents/Resources/passport-route-keys.sqlite"; fi
if [[ -n "$mapped" ]]; then copy_input "$mapped" "$preview/Contents/Resources/passport-mapped-lines.json"; fi
if [[ -n "$ferry" ]]; then copy_input "$ferry" "$preview/Contents/Resources/passport-rail-ferry.json"; fi
if [[ -n "$shide" ]]; then copy_input "$shide" "$preview/Contents/Resources/passport-shide-202501.json"; fi
plutil -replace CFBundleIdentifier -string app.railwayatlas.mac.passport-local "$info"
plutil -replace CFBundleDisplayName -string 铁道漫游·护照测试 "$info"
if [[ "${RA_PASSPORT_LOCAL_EDITION:-}" == r6-20251219 ]]; then
    plutil -insert RailwayPassportLocalEdition -string r6-20251219 "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r6' "$info"
elif [[ "${RA_PASSPORT_LOCAL_EDITION:-}" == r7-service-keys ]]; then
    plutil -insert RailwayPassportLocalEdition -string r7-service-keys "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r7' "$info"
elif [[ "$local_edition" == r8-dated-map ]]; then
    plutil -insert RailwayPassportLocalEdition -string r8-dated-map "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r8' "$info"
elif [[ "$local_edition" == r9-passenger-card ]]; then
    plutil -insert RailwayPassportLocalEdition -string r9-passenger-card "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r9' "$info"
elif [[ "$local_edition" == r10-rail-ferry ]]; then
    plutil -insert RailwayPassportLocalEdition -string r10-rail-ferry "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r10' "$info"
elif [[ "$local_edition" == r11-partial-route ]]; then
    plutil -insert RailwayPassportLocalEdition -string r11-partial-route "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r11' "$info"
elif [[ "$local_edition" == r12-shide ]]; then
    plutil -insert RailwayPassportLocalEdition -string r12-shide "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r12' "$info"
elif [[ "$local_edition" == r13-station-overlap ]]; then
    plutil -insert RailwayPassportLocalEdition -string r13-station-overlap "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r13' "$info"
elif [[ "$local_edition" == r14-owner-review ]]; then
    plutil -insert RailwayPassportLocalEdition -string r14-owner-review "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r14' "$info"
elif [[ "$local_edition" == r15-dated-lookup ]]; then
    copy_input "$query_index" "$preview/Contents/Resources/train-lookup-snapshots.sqlite"
    plutil -insert RailwayPassportLocalEdition -string r15-dated-lookup "$info"
    plutil -replace CFBundleDisplayName -string '铁道漫游·护照 r15' "$info"
fi
plutil -remove CFBundleURLTypes "$info"
plutil -remove UTExportedTypeDeclarations "$info"
codesign --force --sign - "$preview"
codesign --verify --deep --strict "$preview"
printf '本机候选包：%s\n' "$preview"
