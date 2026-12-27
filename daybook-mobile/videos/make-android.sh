#!/usr/bin/env bash
# Films and edits the Daybook use-case videos on an Android phone or emulator with Daybook installed.
#   daybook-mobile/videos/make-android.sh [plumbers ...]      ADB="docker exec phone adb" to use another adb
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; WORK="$(cd "$HERE/../.." && pwd)/build/daybook-videos"
"$HERE/setup.sh"
if [ $# -eq 0 ]; then set -- $(cd "$HERE/scenes" && ls ./*.json | sed 's|^\./||; s|\.json$||'); fi
FAILED=()
for slug in "$@"; do
  dir="$WORK/raw/android-$slug"; rm -rf "$dir"
  { "$WORK/venv/bin/python" "$HERE/record_android.py" "$HERE/scenes/$slug.json" "$dir" &&
    "$WORK/venv/bin/python" "$HERE/compose.py" "$HERE/scenes/$slug.json" "$dir" "$WORK/android" android; } || FAILED+=("$slug")
done
echo "Videos: $WORK/android"
[ ${#FAILED[@]} -eq 0 ] || { echo "Not finished: ${FAILED[*]}" >&2; exit 1; }
