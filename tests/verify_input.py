"""Check release boundaries without starting either live application."""
from pathlib import Path
import re
import subprocess
import sys

if not __debug__:
    raise RuntimeError("assertions required")
root = Path(__file__).resolve().parents[1]
assert sys.argv[1:] in (["debug"], ["release"])


def swift(path):
    return "\n".join(p.read_text() for p in sorted((root / path).glob("*.swift")))


def imports(name):
    app = root / ".build" / sys.argv[1] / ("halcyon-" + name)
    image = app.read_bytes()
    for literal in (b"code/dotfiles/", b"arch-hyprland-dotfiles", b"linearmouse.json", b"profiles/local/"):
        assert literal not in image, (name, literal)
    subprocess.run(["codesign", "--verify", "--strict", app], check=True)
    return set(subprocess.check_output(["nm", "-u", app], text=True).splitlines())


writer = imports("input")
settings = imports("settings")
for binary in writer, settings:
    assert not any(symbol.startswith(("_CGEventPost", "_IOHIDManager", "_IOHIDDeviceOpen",
                                     "_IOHIDEventSystemClientSet", "_AXUIElementPerform", "_AXUIElementSet",
                                     "_CGWarp", "_CGRequest", "_CGRegisterScreen", "_CGDisplayCreateImage",
                                     "_AXIsProcessTrustedWithOptions", "_CGEventCreateKeyboard")) for symbol in binary)
assert {"_CGEventTapCreate", "_IOHIDServiceClientSetProperty", "_AXIsProcessTrusted"} <= writer
assert not any(symbol.startswith(("_CGEventTap", "_IOHID", "_AXUIElement")) for symbol in settings)
source = swift("apps/input-session")
assert "eventsOfInterest:" in source and source.count("eventsOfInterest:") == source.count(
    "eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue")
assert source.count("IOHIDServiceClientSetProperty(") == 1
assert not re.search(r"\.keyDown|\.keyUp|\.flagsChanged|\.mouseMoved|\.post\(|NSAppleScript|Timer\(|"
                     r"AXUIElement|CGEventSource|CGRequest|\.keyboardEvent|\.eventSourceUnixProcessID", source)
assert 'IOHIDEventGetSenderID' in source and 'CGEventCopyIOHIDEvent' in source
assert 'IOHIDEventSystemClientCreate' in source and "guard !matches.isEmpty" in source
assert "if builtIn { return pad" in source and 'case "USB"' in source
assert "Self.identify(handle) == target" in source and 'Self.conflict' in source
assert "profiles/local" not in source and "linearmouse.json" not in source
ui = swift("packages/settings")
assert not re.search(r"ProfileSnapshot\.current|FileManager|NSWorkspace|Journal\.local|CGEvent|IOHID|\.post\(", ui)
host = swift("apps/settings")
assert "io.halcyon.settings" in host and "LOCK_SH | LOCK_NB" in host
assert "journal.stop()" in host and "readings.stop()" in host
assert "NSAppleScript" not in host and "Process()" not in host
assert not re.search(r"IOHID|CGEvent|NSWorkspace|NSApplication|ApplicationServices|import AppKit", swift("packages/input"))
print("PASS · wheel-only writer, no global settings, key events or injection, isolated native Settings")
