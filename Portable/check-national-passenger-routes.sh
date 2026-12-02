#!/bin/bash
# Compare both public catalogues end to end. No passport, sign-in or network import is needed.
set -euo pipefail
if [[ $# != 3 && $# != 4 ]]; then
    echo '用法：bash check-national-passenger-routes.sh 随包的paths目录 路路通JSON 新结果目录 [已有的SwiftPM发行构建目录]' >&2
    exit 2
fi
paths=$1; lulu=$2; result=$3; build=${4:-}
if [[ ! -f "$paths/index.json" || ! -f "$lulu" || -e "$result" || -L "$result" ]]; then
    echo '请检查 paths/index.json 和路路通 JSON 是否存在；结果目录必须是新路径。' >&2
    exit 2
fi
[[ "$paths" = /* && "$lulu" = /* && "$result" = /* ]]
cd "$(dirname "$0")/.."
if [[ -z "$build" ]]; then
    swift build -c release --product RailwayAtlasCheck
    build=$(swift build -c release --show-bin-path)
fi
[[ -d "$build/Modules" && -d "$build/RailwayCore.build" ]]
mkdir -m 700 "$result"
swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$result/module-cache" -I "$build/Modules" -I Sources/CSQLite \
    Portable/PassportRouteAudit.swift "$build"/RailwayCore.build/*.swift.o -lsqlite3 -o "$result/route-audit"
"$result/route-audit" national "$paths" - - "$result/national.json"
"$result/route-audit" lulu-all "$paths" "$lulu" - "$result/lulu.json"
