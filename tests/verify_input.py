"""Check release boundaries without starting either live application."""
import json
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


def check_example():
    # This pair must be usable without any device, private profile or migration.
    example = json.loads((root / "profiles/example.json").read_text())
    keyboard = json.loads((root / "profiles/keyboard.example.json").read_text())
    # Workspace 8 is the last assigned slot. Without it the map names an unknown action.
    fewer = dict(example, banks=[[1, 2, 3, 4], [5, 6, 7]])
    checker = root / ".build" / sys.argv[1] / "halcyon-keyboard-check"
    for candidate, desktop, code in [(keyboard, example, 0), (keyboard, fewer, 65),
                                     (dict(keyboard, unknown=True), example, 65),
                                     (keyboard, dict(example, bindings={}), 65)]:
        content = json.dumps(dict(keyboard=candidate, profile=desktop))
        result = subprocess.run([checker, "check"], input=content, text=True, capture_output=True, timeout=5)
        assert result.returncode == code, result.stdout


check_example()
writer = imports("input")
settings = imports("settings")
for binary in writer, settings:
    assert not any(symbol.startswith(("_CGEventPost", "_IOHIDManager", "_IOHIDDeviceOpen",
                                     "_IOHIDEventSystemClientSet",
                                     "_CGWarp", "_CGRequest", "_CGRegisterScreen", "_CGDisplayCreateImage",
                                     "_AXIsProcessTrustedWithOptions", "_CGEventCreateKeyboard")) for symbol in binary)
assert {"_CGEventTapCreate", "_IOHIDServiceClientSetProperty", "_AXIsProcessTrusted"} <= writer
assert not any(symbol.startswith(("_CGEventTap", "_IOHID", "_AXUIElement")) for symbol in settings)
picker = (root / "integrations/clipboard/OpenPanel.swift").read_text()
assert {"_AXUIElementPerformAction", "_AXUIElementSetAttributeValue"} <= writer
assert picker.count("AXUIElementSetAttributeValue(") == 2
assert 'AXUIElementSetAttributeValue(field, "AXValue"' in picker
assert 'AXUIElementSetAttributeValue(list, "AXSelectedRows"' in picker
assert picker.count("AXUIElementPerformAction(") == 3
assert 'read(value, "AXIdentifier") as? String == "open-panel"' in picker and 'current(target)' in picker
for adapter in (root / "integrations/clipboard").glob("*.swift"):
    if adapter.name != "OpenPanel.swift":
        assert not re.search(r"AXUIElement|CGEvent", adapter.read_text())
source = swift("apps/input-session")
assert "eventsOfInterest:" in source and source.count("eventsOfInterest:") == source.count(
    "eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue")
assert source.count("IOHIDServiceClientSetProperty(") == 1
assert not re.search(r"\.keyDown|\.keyUp|\.flagsChanged|\.mouseMoved|\.post\(|NSAppleScript|Timer\(|"
                     r"AXUIElement|CGEventSource|CGRequest|\.keyboardEvent|\.eventSourceUnixProcessID", source)
assert 'IOHIDEventGetSenderID' in source and 'CGEventCopyIOHIDEvent' in source
assert 'IOHIDEventSystemClientCreate' in source and "guard !matches.isEmpty" in source
assert "if builtIn { return pad" in source and 'case "USB"' in source
assert "Self.identify(handle) == target" in source
assert "profiles/local" not in source and "linearmouse.json" not in source
keyboard = swift("apps/keyboard-session")
engine = swift("packages/keyboard")
assert "KeyboardService(sender:" in source and "keyboard.attachment(active:" in source
assert "KeyboardEntry.run(arguments[0])" in source and "installedBundle" in source
assert keyboard.count("eventsOfInterest: mask") == keyboard.count("eventsOfInterest: Self.mask") == 1
assert "IsSecureEventInputEnabled()" in keyboard and "AXIsProcessTrusted()" in keyboard
# Chords in password fields are registered one by one, from the owner's map, only while macOS hides keys.
assert keyboard.count(" RegisterEventHotKey(") == 1 and keyboard.count("passwords.set(") == 1
assert re.search(r"let current, IsSecureEventInputEnabled\(\) \{\s+view = PasswordView", keyboard)
assert keyboard.count("IOHIDServiceClientSetProperty(") == 1 and 'try mapping(info) == previous' in keyboard
assert "profile.keyboardEnrolled" in (root / "apps/wm-session/KeyboardServer.swift").read_text()
assert "KeyChannel.accept" in (root / "apps/wm-session/KeyboardServer.swift").read_text()
assert "snapshot.keyboardEnrolled" in keyboard
assert "KeyFilter.preflight()" in keyboard and "lease.release(hardware)" in keyboard
assert "IOHIDServiceClientConformsTo(handle, 1, 6)" in keyboard
assert '["--key-guardian"]' in keyboard
display = (root / "apps/keyboard-session/BuiltInDisplay.swift").read_text()
assert re.findall(r'dlsym\(process, "(\w+)"\)', keyboard) == ["CGSConfigureDisplayEnabled"]
assert display.count("dlsym(") == keyboard.count("dlsym(") == 1 and ".forAppOnly" in display
assert not re.search(r"CGEventPost|\.post\(|[Uu]nicodeString|[Kk]eyboardGetUnicode|keyState\(|"
                     r"IOHIDDeviceOpen|IOHIDManager|NSAppleScript|shell_command|\.characters|"
                     r"CGRequest|disableSecure|DisableSecure|AXUIElement|\.mouseMoved|URLSession", keyboard)
assert not re.search(r"AppKit|NSWorkspace|FileManager|CGEvent|IOHID|NotificationCenter|Process\(|"
                     r"NSPasteboard|NSAppleScript|/Users/|Karabiner|shell_command|\.post\(", engine)
assert "getIntegerValueField(.keyboardEventKeycode)" in keyboard
assert not any(s.startswith("_CGEventKeyboardGetUnicodeString") for s in writer)
for arg in ("--keyboard-enable", "--key-guardian", "--keyboard-bypass", "--stream-start", "--arm-files"):
    assert subprocess.run([root / ".build" / sys.argv[1] / "halcyon-input", arg],
                          stdin=subprocess.DEVNULL, timeout=4).returncode == 64
for arg in ("--copy-files", "--suite-status"):
    assert subprocess.run([root / ".build" / sys.argv[1] / "halcyon-input", arg],
                          stdin=subprocess.DEVNULL, timeout=4).returncode == 77
ui = swift("packages/settings")
assert not re.search(r"ProfileSnapshot\.current|FileManager|NSWorkspace|Journal\.local|CGEvent|IOHID|\.post\(", ui)
host = swift("apps/settings")
assert "io.halcyon.settings" in host and "LOCK_SH | LOCK_NB" in host
assert "journal.stop()" in host and "readings.stop()" in host
assert "NSAppleScript" not in host and "Process()" not in host
assert not re.search(r"IOHID|CGEvent|NSWorkspace|NSApplication|ApplicationServices|import AppKit", swift("packages/input"))
print("PASS · isolated wheel and keyboard filters, no raw text capture or event posting, Settings has no device writer")
