"""Exercise actual CLI readback without ever giving it a live mode."""
import json
from pathlib import Path
import subprocess as sub
import sys

if not __debug__:
    raise RuntimeError("verification requires assertions")

folder, media = map(Path, sys.argv[1:])
app, fixture = [folder / name for name in ("halcyon-capture", "halcyon-capture-check")]
symbols, private = (sub.check_output(["xcrun", "nm", executable], text=True) for executable in (app, fixture))
for item in ("_CGPreflightScreenCaptureAccess", "_CGRequestScreenCaptureAccess", "_SCScreenshotManager",
             "_SCStream", "_SCRecordingOutput", "_SCShareableContent"):
    assert item in symbols and item not in private, item
for item in ("CaptureChecks", "_posix_spawn", "_AXUIElement", "_RegisterEventHotKey", "_CGEventPost",
             "_CGEventTapCreate", "NativeObservation", "WindowSession", "_listen", "_system\n"):
    assert item not in symbols, item
controller = Path("apps/capture/Controller.swift").read_text()
assert controller.count("CGRequestScreenCaptureAccess()") == 1
yield_receipt = controller.split("private func yieldReceiptToNewCapture()")[1].split("func begin")[0]
assert all(rule in yield_receipt for rule in ("phase == .receipt", "!island.held", "launchDate", "!$0.isTerminated",
                                             "$0.processIdentifier != getpid()", "> birth", "quit()"))
assert "postNotificationName" not in controller and "surfaceChanged.publish()" in controller
assert "CGRequestScreenCaptureAccess()" in controller.split("case .allow where phase == .permission:")[1].split("case .settings")[0]
assert all("CGRequestScreenCaptureAccess" not in p.read_text() for p in Path("apps/capture").glob("*.swift")
           if p.name != "Controller.swift")
view = Path("integrations/capture-ui/IslandView.swift").read_text()
assert all(name not in view for name in ("NSWorkspace", "NSDraggingItem", "SavedCapture", "NSPasteboard"))
host = Path("apps/capture/IslandWindow.swift").read_text()
assert all(check in host for check in ("event.window === panel", "card.dragTarget == rect",
                                       "NSDraggingItem(pasteboardWriter: saved.file as NSURL)"))
source = Path("apps/capture/Source.swift").read_text()
assert "config.captureMicrophone = false" in source
clipping = Path("apps/capture/Clipping.swift").read_text()
assert clipping.count("captureMicrophone") == 1 and clipping.count("requestAccess(for: .audio)") == 1
assert "wanted ? await AVCaptureDevice.requestAccess(for: .audio) : false" in clipping
assert "CaptureLayers.omit($0.bundleIdentifier)" in source
assert "!CaptureLayers.omit(window.owningApplication?.bundleIdentifier)" in source
screens = Path("apps/capture/Screens.swift").read_text()
assert "let app = NSRunningApplication(processIdentifier: pid)" in screens
assert "choose(at: point, in: list, ignoring: getpid())" in screens
assert "layer == .floating && WorkspaceClient.accepts(app)" in screens
assert "target.current" in source and "window.windowLayer == target.layer.rawValue" in source


def cli(*args, expected=0):
    result = sub.run([app, *args], stdin=sub.DEVNULL, capture_output=True, timeout=15)
    assert result.returncode == expected, (args[0], result.returncode)
    if expected:
        assert not result.stdout and str(media).encode() not in result.stderr
    return result.stdout


assert b"inspect FILE" in cli("--help")
for name, width in [("clip.mp4", 320), ("clip.gif", 320), ("chart.png", 640)]:
    decoded = json.loads(cli("inspect", media / name))
    assert decoded["format"] == name.split(".")[1] and decoded["width"] == width
    assert decoded["height"] == width * 9 // 16 and not decoded["audio"]
    assert set(decoded) <= {"format", "width", "height", "audio", "images", "seconds"}
    assert abs(decoded["seconds"] - (0 if width == 640 else 2)) < 0.06
movie = media / "clip.mp4"
early, late = [cli("frame", movie, mark) for mark in ("0.1", "1.6")]
assert early != late and all(frame.startswith(b"\x89PNG\r\n\x1a\n") for frame in (early, late))
for value in ("-1", "NaN", "inf", "2", "tomorrow"):
    cli("frame", movie, value, expected=65)
cli("inspect", media / "missing.png", expected=65)
cli("inspect", "https://invalid.invalid/media.png", expected=65)
cli("frame", media / "chart.png", "0.1", expected=65)
cli("live", "frame", expected=64)
print("PASS · production media introspection, privacy, timestamp and permission boundaries")
