#!/bin/bash
# Package a local, separately launchable candidate without changing the installed app.
# The signed release is the source of static map resources; all changes in this candidate
# that affect the native product live in the Swift executable.
set -euo pipefail
if [[ $# != 3 ]]; then
    echo '用法：prepare-passport-preview.sh 已编译的RailwayAtlas 已安装的0.9.0.app 新的输出.app' >&2
    exit 2
fi
binary=$1
release=$2
preview=$3
[[ -x "$binary" && -d "$release/Contents/Resources/station-directory" && ! -e "$preview" && ! -L "$preview" ]]
[[ "$preview" = /*.app && "$preview" != "$release" ]]
info="$release/Contents/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$info")" = app.railwayatlas.mac ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$info")" = 0.9.0 && "$(plutil -extract CFBundleVersion raw "$info")" = 1 ]]
codesign --verify --deep --strict "$release"
ditto --norsrc --noextattr "$release" "$preview"
info="$preview/Contents/Info.plist"
cp "$binary" "$preview/Contents/MacOS/RailwayAtlas"
plutil -replace CFBundleIdentifier -string app.railwayatlas.mac.passport-local "$info"
plutil -replace CFBundleDisplayName -string 铁道漫游·护照测试 "$info"
plutil -remove CFBundleURLTypes "$info"
plutil -remove UTExportedTypeDeclarations "$info"
codesign --force --sign - "$preview"
codesign --verify --deep --strict "$preview"
printf '本机候选包：%s\n' "$preview"
