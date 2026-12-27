"""Turns the filming test's scene times into marks.json, in seconds from the start of the recording."""
import json, pathlib, sys

folder = pathlib.Path(sys.argv[1])
begun = float((folder / "start.txt").read_text())
for test in json.loads((folder / "attachments" / "manifest.json").read_text()):
    for item in test.get("attachments", []):
        if (item.get("suggestedHumanReadableName") or "").startswith("daybook-marks"):
            scenes = json.loads((folder / "attachments" / item["exportedFileName"]).read_text())
            marks = [{"keep": [[round(s["start"] - begun, 3), round(s["end"] - begun, 3)]]} for s in scenes]
            (folder / "marks.json").write_text(json.dumps(marks))
            sys.exit(0)
sys.exit("The test left no scene times")
