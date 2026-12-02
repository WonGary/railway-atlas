#!/bin/bash
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
parent="$HOME/Library/Application Support/RailwayAtlas/RouteAudits"
if [[ $# == 2 && "$1" == --output-parent && "$2" == /* ]]; then parent=$2
elif [[ $# != 0 ]]; then echo '可双击运行，也可传 --output-parent 绝对路径。' >&2; exit 2; fi
app="$HOME/Applications/Railway Atlas Passport r14.app"
lib="$HOME/Library/Application Support/RailwayAtlas/Experiences/TimetableLibrary"
old="$HOME/Library/Application Support/Railway Atlas Development/路路通归档-20251219-c778bfc87751/lulutong.json"
july="$HOME/Library/Application Support/Railway Atlas Development/路路通归档-20260711-036da2fe3658/lulutong.json"
exec python3 -B "$here/tools/audit-all-local-editions.py" "$here/tools/route-audit-r14" "$app/Contents/Resources/station-directory/paths" "$lib" "$old" "$parent" --signed-july "$july"
