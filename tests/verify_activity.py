"""Prevent activity reporting from expanding observer authority or logging private data."""
from pathlib import Path
import re
import subprocess

if not __debug__:
    raise RuntimeError("verification requires assertions")

for folder in ["packages/activity", "tools/activity-read", "apps/activity"]:
    for source in Path(folder).glob("*.swift"):
        body = source.read_text()
        assert not re.search(r"AppKit|NSWorkspace|NSPasteboard|CGEvent|URLSession|ScreenCaptureKit|"
                             r"localizedDescription|UserDefaults|NSAppleScript|\.environment\b", body), source

for folder in ["apps/capture", "apps/wm-session", "apps/bar", "apps/preview", "apps/shadow"]:
    assert any("Activity.start(" in p.read_text() for p in Path(folder).glob("*.swift")), folder
for file, name in [("apps/wm-session/Incumbent.swift", "TrialError"), ("apps/wm-session/Protocol.swift", "Withheld")]:
    definition = Path(file).read_text().split(f"enum {name}:", 1)[1].split("}", 1)[0].split("package static", 1)[0]
    causes = Path("packages/activity/Events.swift").read_text().split("enum Cause:", 1)[1].split("}", 1)[0]
    for line in re.findall(r"^\s*case ([a-zA-Z, ]+)", definition, re.M):
        for code in line.split(", "):
            assert re.search(rf"\b{code.strip()}\b", causes), code
for mode in ("debug", "release"):
    binary = Path(".build") / mode / "halcyon-activity"
    symbols = subprocess.check_output(["xcrun", "nm", "-uj", binary], text=True)
    assert "_sqlite3_open_v2" in symbols
    assert not re.search(r"_AXUIElement|_CGEvent|_CGWindowList|_SCStream|_RegisterEventHotKey|"
                         r"_NSPasteboard|_posix_spawn|_socket$|_listen$|_kill$", symbols, re.M)
print("PASS · suite event coverage, WM reason vocabulary and reader isolation")
