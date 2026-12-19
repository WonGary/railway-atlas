#!/bin/bash
# 用 SwiftPM 的 Debug 对象运行完整选线测试，不写入用户护照。
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
package="${1:-$root}"
build="${2:-$package/.build}"
swift build --package-path "$package" --scratch-path "$build" --product RailwayAtlas --jobs 4 --disable-sandbox
products="$(swift build --package-path "$package" --scratch-path "$build" --show-bin-path)"
run="$(mktemp -d)"
trap 'test ! -f "$run/line-focus-check" || unlink "$run/line-focus-check"; rmdir "$run"' EXIT
swiftc -parse-as-library -module-cache-path "$build/ModuleCache" -I "$products/Modules" \
    -Xcc "-fmodule-map-file=$package/Sources/CSQLite/module.modulemap" \
    "$root/QA/LineFocusCheck.swift" "$products"/RailwayAtlas.build/*.swift.o "$products"/RailwayCore.build/*.swift.o \
    -o "$run/line-focus-check"
shift "$(( $# > 2 ? 2 : $# ))"
if [[ " $* " == *" --station-gaps "* ]]; then
    "$run/line-focus-check" 富西线 --mapkit --station-gaps "$root/Scripts/line-overview-inputs"
    exit 0
fi
"$run/line-focus-check" 富西线 "$@"
"$run/line-focus-check" 陇海线 "$@"
