#!/bin/bash
# Exercise the actual Mac JourneyStore with a synthetic passport, without opening the app.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ $# -lt 1 || $# -gt 2 || ! -d "$1/Modules/RailwayCore.swiftmodule" && ! -f "$1/Modules/RailwayCore.swiftmodule" ]]; then
    echo '用法：bash Portable/check-owner-store.sh 已构建的SwiftPM发行目录 [fare]' >&2
    exit 2
fi
case "${2:-owner}" in
    owner) test_source=Portable/check-owner-store.swift ;;
    fare) test_source=Portable/check-passport-fare-store.swift ;;
    *) exit 2 ;;
esac
build=$(cd "$1" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/rail-owner-store.XXXXXXXX")
trap '[[ -d "$tmp" && ${tmp##*/} == rail-owner-store.* ]] && /bin/rm -r -- "$tmp"' EXIT
app=Sources/RailwayAtlas/Stores
{
    sed -n '1,/^}/p' "$app/ExperienceStore.swift"
    sed -n '1,/^}/p' "$app/PassportActivityStore.swift"
    cat "$test_source"
} | xcrun swiftc -whole-module-optimization -parse-as-library -target "$(uname -m)-apple-macos14" \
    -module-cache-path "$tmp/modules" -I "$build/Modules" -I Sources/CSQLite - \
    "$build"/RailwayCore.build/*.swift.o -lsqlite3 -o "$tmp/check-owner-store"
"$tmp/check-owner-store"
