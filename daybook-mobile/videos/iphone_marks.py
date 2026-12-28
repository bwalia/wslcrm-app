"""Turns the filming test's scene times into marks.json, in seconds from the start of the recording.

The Simulator only starts writing when the screen first changes, some seconds after it says it has, so the clock can't be
trusted. Instead the test closes the app when it is done: find that moment in the picture and count back from it.
"""
import json, pathlib, subprocess, sys
import imageio_ffmpeg
import numpy as np

W, H, FPS = 90, 196, 10


def closed_at(movie):
    """When the app gives way to the Home Screen, which is the last thing filmed."""
    raw = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-i", str(movie), "-vf", f"fps={FPS},scale={W}:{H}",
                          "-pix_fmt", "gray", "-f", "rawvideo", "-"], capture_output=True, check=True).stdout
    frames = np.frombuffer(raw, np.uint8).reshape(-1, H, W).astype(int)
    other = np.flatnonzero(np.abs(frames - frames[-1]).mean(axis=(1, 2)) > 20)
    if not len(other): sys.exit("The recording doesn't show the app closing")
    return (other[-1] + 1) / FPS


def main(folder):
    begun = float((folder / "start.txt").read_text())
    for test in json.loads((folder / "attachments" / "manifest.json").read_text()):
        for item in test.get("attachments", []):
            if (item.get("suggestedHumanReadableName") or "").startswith("daybook-marks"):
                film = json.loads((folder / "attachments" / item["exportedFileName"]).read_text())
                zero = film["closed"] + 0.3 - closed_at(folder / "raw.mov")   # closing takes a moment to show
                print(f"The recording began {zero - begun:.1f}s after it said so")
                if not -2 < zero - begun < 30: sys.exit("The recording and the test don't line up")
                marks = [{"keep": [[round(m["start"] - zero, 3), round(m["end"] - zero, 3)] for m in scene]} for scene in film["scenes"]]
                (folder / "marks.json").write_text(json.dumps(marks))
                return
    sys.exit("The test left no scene times")


if __name__ == "__main__": main(pathlib.Path(sys.argv[1]))
