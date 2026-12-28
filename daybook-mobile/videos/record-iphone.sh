#!/usr/bin/env bash
# Films the Daybook use-case videos on the iPhone Simulator, then edits them. Needs a Mac with Xcode.
#
#   daybook-mobile/videos/record-iphone.sh              # all ten
#   daybook-mobile/videos/record-iphone.sh plumbers     # one or more, by name (see scenes/)
#
# Finished videos, captions and covers go to build/daybook-videos/iphone. Each use case takes two or three
# minutes to film, and it opens the public read-only demos, so nothing is changed and no password is needed.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"; cd "$ROOT"
WORK="$ROOT/build/daybook-videos"; OUT="$WORK/iphone"; DERIVED="${DERIVED_DATA:-$ROOT/build/dd-daybook-videos}"
DEVICE="${DEVICE:-iPhone 17}"
mkdir -p "$OUT"
if [ $# -eq 0 ]; then set -- $(cd "$HERE/scenes" && ls ./*.json | sed 's|^\./||; s|\.json$||'); fi
for slug in "$@"; do [ -f "$HERE/scenes/$slug.json" ] || { echo "No script called $slug" >&2; exit 1; }; done

"$HERE/setup.sh"
PY="$WORK/venv/bin/python"

UDID=$(xcrun simctl list devices available -j | "$PY" -c 'import json,sys; n=sys.argv[1]; print(next((d["udid"] for ds in json.load(sys.stdin)["devices"].values() for d in ds if d["name"]==n), ""))' "$DEVICE")
[ -n "$UDID" ] || { echo "No simulator called $DEVICE. Set DEVICE to one from: xcrun simctl list devices" >&2; exit 1; }
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl status_bar "$UDID" override --time 09:41 --batteryState charged --batteryLevel 100 --cellularMode active --cellularBars 4 --wifiBars 3
REC=
trap '[ -z "$REC" ] || kill -INT $REC 2>/dev/null || true; xcrun simctl status_bar "$UDID" clear 2>/dev/null || true' EXIT

echo "== Building"
xcodegen generate --quiet
xcodebuild build-for-testing -project WSLCRM.xcodeproj -scheme Daybook -destination "id=$UDID" -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO >"$WORK/build.log" 2>&1 || { grep -E "error:" "$WORK/build.log" | head -20; echo "Build failed: $WORK/build.log" >&2; exit 1; }

FAILED=()

# One take. Returns 3 if the recording lost time, which is worth another go.
film() {
  local slug=$1 dir ok; echo "== Filming $slug"
  dir="$WORK/raw/iphone-$slug"; rm -rf "$dir"; mkdir -p "$dir"
  "$PY" "$HERE/tts.py" "$HERE/scenes/$slug.json" >"$dir/script.json"
  xcrun simctl io "$UDID" recordVideo --codec h264 --force "$dir/raw.mov" >"$dir/record.log" 2>&1 & REC=$!
  for _ in $(seq 100); do grep -q "Recording started" "$dir/record.log" && break; sleep 0.1; done
  "$PY" -c 'import time; print(f"{time.time():.3f}")' >"$dir/start.txt"
  ok=1
  TEST_RUNNER_DAYBOOK_VIDEO="$(cat "$dir/script.json")" xcodebuild test-without-building -project WSLCRM.xcodeproj -scheme Daybook \
    -destination "id=$UDID" -derivedDataPath "$DERIVED" -resultBundlePath "$dir/result.xcresult" \
    -only-testing:WSLCRMUITests/DaybookVideoUITests/testFilm >"$dir/test.log" 2>&1 || ok=0
  kill -INT $REC 2>/dev/null || true; wait $REC 2>/dev/null || true; REC=
  if [ $ok = 0 ]; then grep -E "error:" "$dir/test.log" | head -5; return 1; fi
  xcrun xcresulttool export attachments --path "$dir/result.xcresult" --output-path "$dir/attachments" >/dev/null
  "$PY" "$HERE/iphone_marks.py" "$dir" || return $?
  "$PY" "$HERE/compose.py" "$HERE/scenes/$slug.json" "$dir" "$OUT" ios
}

for slug in "$@"; do
  for take in 1 2 3; do
    code=0; film "$slug" || code=$?
    [ $code = 3 ] || break
    echo "The recorder lost some of $slug (take $take)"
  done
  [ $code = 0 ] || FAILED+=("$slug")
done
echo "Videos: $OUT"
[ ${#FAILED[@]} -eq 0 ] || { echo "Not finished: ${FAILED[*]} (logs in $WORK/raw)" >&2; exit 1; }
