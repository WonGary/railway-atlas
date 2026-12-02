#!/bin/bash
# Assemble an independent local candidate; no writes to installed applications or user stores.
set -euo pipefail
[[ $# == 6 ]] || { echo "usage: $0 published.app historical-resources arm64-program intel-program lookup.sqlite new.app" >&2; exit 2; }
base=$1; historical=$2; arm=$3; intel=$4; lookup=$5; target=$6
src="$(cd "$(dirname "$0")/.." && pwd)/Sources/RailwayAtlas/Resources"
[[ "$target" == /*.app && ! -e "$target" && ! -L "$target" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$base/Contents/Info.plist")" == app.railwayatlas.mac ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$base/Contents/Info.plist")" == 0.9.0 ]]
codesign --verify --deep --strict "$base"
lipo "$arm" -verify_arch arm64; lipo "$intel" -verify_arch x86_64
[[ "$(sqlite3 -readonly "$lookup" 'pragma application_id; pragma user_version; pragma quick_check;')" == $'1380012881\n1\nok' ]]
for name in public-passenger-calendar.sqlite passport-route-keys.sqlite passport-mapped-lines.json passport-track-witnesses.json passport-rail-ferry.json passport-shide-202501.json; do
    [[ -f "$historical/$name" && ! -L "$historical/$name" ]]
done
cp -cR "$base" "$target"
res="$target/Contents/Resources"
# Create a new universal executable; never modify an input slice.
lipo -create "$arm" "$intel" -output "$target/Contents/MacOS/RailwayAtlas"
for name in public-passenger-calendar.sqlite passport-route-keys.sqlite passport-mapped-lines.json passport-track-witnesses.json passport-rail-ferry.json passport-shide-202501.json; do
    cp -c "$historical/$name" "$res/$name"
done
cp -c "$lookup" "$res/train-lookup-snapshots.sqlite"
for name in RailSpecimenTrain-Regular.ttf RailSpecimenBody-Regular.ttf RailSpecimenFare-Regular.ttf specimen-editor.json TICKET-FONTS.txt; do cp "$src/$name" "$res/Resources/$name"; done
plutil -replace RailwayPassportLocalEdition -string r16-type04-dates "$target/Contents/Info.plist"
codesign --force --sign - "$target"
codesign --verify --deep --strict "$target"
lipo -archs "$target/Contents/MacOS/RailwayAtlas"
