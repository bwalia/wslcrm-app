"""Turns the filming test's scene times into marks.json, in seconds from the start of the recording.

The Simulator starts writing late and sometimes loses seconds early on, so its clock can't be trusted. Instead the test
opens the app from the Home Screen just before the film and closes it just after. Find both moments in the picture: if they
are as far apart as the test says, nothing was lost between them. If not, exit with 3, and record-iphone.sh films it again.
"""
import json, pathlib, subprocess, sys
import imageio_ffmpeg
import numpy as np

W, H, FPS = 90, 196, 10


def open_and_close(movie):
    """When the app last came up from the Home Screen, and when it gave way to it at the end."""
    raw = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-i", str(movie), "-vf", f"fps={FPS},scale={W}:{H}",
                          "-pix_fmt", "gray", "-f", "rawvideo", "-"], capture_output=True, check=True).stdout
    frames = np.frombuffer(raw, np.uint8).reshape(-1, H, W).astype(int)
    home = np.abs(frames - frames[-1]).mean(axis=(1, 2)) <= 20
    if home.all(): sys.exit("The recording doesn't show the app")
    close = np.flatnonzero(~home)[-1] + 1
    before = np.flatnonzero(home[:close])
    if not len(before): sys.exit("The recording doesn't show the app opening")
    return (before[-1] + 1) / FPS, close / FPS


def main(folder):
    begun = float((folder / "start.txt").read_text())
    for test in json.loads((folder / "attachments" / "manifest.json").read_text()):
        for item in test.get("attachments", []):
            if (item.get("suggestedHumanReadableName") or "").startswith("daybook-marks"):
                film = json.loads((folder / "attachments" / item["exportedFileName"]).read_text())
                opened, closed = open_and_close(folder / "raw.mov")
                lost = (film["closed"] - film["opened"]) - (closed - opened)
                zero = film["closed"] + 0.3 - closed   # closing takes a moment to show
                print(f"The recording began {zero - begun:.1f}s after it said so, and lost {lost:.1f}s during the film")
                if abs(lost) > 1.5: sys.exit(3)
                marks = [{"keep": [[round(m["start"] - zero, 3), round(m["end"] - zero, 3)] for m in scene]} for scene in film["scenes"]]
                (folder / "marks.json").write_text(json.dumps(marks))
                return
    sys.exit("The test left no scene times")


if __name__ == "__main__": main(pathlib.Path(sys.argv[1]))
