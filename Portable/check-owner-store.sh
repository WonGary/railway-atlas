#!/bin/bash
# Exercise the actual Mac JourneyStore with a synthetic passport, without opening the app.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ $# != 1 || ! -d "$1/Modules/RailwayCore.swiftmodule" && ! -f "$1/Modules/RailwayCore.swiftmodule" ]]; then
    echo '用法：bash Portable/check-owner-store.sh 已构建的SwiftPM发行目录（含 Modules 和 RailwayCore.build）' >&2
    exit 2
fi
build=$(cd "$1" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/rail-owner-store.XXXXXXXX")
trap '[[ -d "$tmp" && ${tmp##*/} == rail-owner-store.* ]] && /bin/rm -r -- "$tmp"' EXIT
app=Sources/RailwayAtlas/Stores
{
    sed -n '1,/^}/p' "$app/ExperienceStore.swift"
    sed -n '1,/^}/p' "$app/PassportActivityStore.swift"
    cat Portable/check-owner-store.swift
} | xcrun swiftc -whole-module-optimization -parse-as-library -target "$(uname -m)-apple-macos14" \
    -module-cache-path "$tmp/modules" -I "$build/Modules" -I Sources/CSQLite - \
    "$build"/RailwayCore.build/*.swift.o -lsqlite3 -o "$tmp/check-owner-store"
"$tmp/check-owner-store"
