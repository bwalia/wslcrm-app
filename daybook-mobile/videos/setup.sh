#!/usr/bin/env bash
# Gets what the editor needs into build/daybook-videos, once: Python tools with ffmpeg, the narrator's voice
# (Kokoro, open source, runs on this computer; about 350 MB) and the brand fonts (Google Fonts, open licence).
set -euo pipefail
WORK="$(cd "$(dirname "$0")/../.." && pwd)/build/daybook-videos"; mkdir -p "$WORK/models" "$WORK/fonts"; cd "$WORK"
if [ ! -d venv ]; then
  # The voice needs Python 3.10 or later; the one that comes with a Mac is older.
  for p in python3.13 python3.12 python3.11 python3.10 python3; do
    command -v $p >/dev/null && $p -c 'import sys; sys.exit(sys.version_info < (3, 10))' && { $p -m venv venv; break; }
  done
  [ -d venv ] || { echo "Needs Python 3.10 or later: brew install python@3.13" >&2; exit 1; }
fi
venv/bin/python -c 'import kokoro_onnx, soundfile, imageio_ffmpeg, PIL' 2>/dev/null || venv/bin/pip install -q kokoro-onnx soundfile imageio-ffmpeg pillow
get() { [ -s "$1" ] || { curl -fsSL -o "$1.part" "$2" && mv "$1.part" "$1"; }; }
VOICE=https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0
get models/kokoro-v1.0.onnx $VOICE/kokoro-v1.0.onnx
get models/voices-v1.0.bin $VOICE/voices-v1.0.bin
FONTS=https://raw.githubusercontent.com/google/fonts/main/ofl
get fonts/Unbounded.ttf "$FONTS/unbounded/Unbounded%5Bwght%5D.ttf"
get fonts/Poppins-SemiBold.ttf $FONTS/poppins/Poppins-SemiBold.ttf
get fonts/Poppins-Medium.ttf $FONTS/poppins/Poppins-Medium.ttf
