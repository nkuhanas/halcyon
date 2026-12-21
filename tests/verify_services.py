"""Review tripwires in addition to the Swift behavior checks. Offline only."""
import json
from pathlib import Path
import re
import subprocess
import sys

if not __debug__:
    raise RuntimeError("assertions required")
assert sys.argv[1:] in [["debug"], ["release"]]
root = Path(__file__).resolve().parents[1]
products = root / ".build" / sys.argv[1]


def swift(folder):
    return "\n".join(p.read_text() for p in sorted((root / folder).glob("*.swift")))


manifest = json.loads(subprocess.check_output(["xcrun", "swift", "package", "dump-package"], cwd=root))
targets = {item["name"]: {next(iter(dep.values()))[0] for dep in item["dependencies"]} for item in manifest["targets"]}
assert not manifest["dependencies"] and manifest["swiftLanguageVersions"] == ["6"]


def owners(name):
    linked = {name}
    while True:
        more = set.union(linked, *(targets[n] for n in linked))
        if linked == more:
            return linked & {"ClipboardServices", "MachineServices", "SuiteLink", "ServiceChecks"}
        linked = more


assert not targets["SuiteModel"] and not owners("WindowManager")
assert owners("InputApp") == {"ClipboardServices", "SuiteLink"}
assert owners("SettingsApp") == {"SuiteLink"}
assert owners("StatusBar") == {"MachineServices", "SuiteLink"}
assert owners("ServiceChecks") == {"ServiceChecks", "SuiteLink", "MachineServices", "ClipboardServices"}
assert not re.search(r"import (AppKit|IOKit)|NSPasteboard|NSWorkspace|AXUIElement|ProfileSnapshot",
                     swift("packages/suite"))
clipboard, machine, link = [swift("integrations/" + folder) for folder in ("clipboard", "machine", "suite-link")]
assert not re.search(r"CGEvent|CGWarp|NSAppleScript|osascript|CGRequest|URLSession|FileHandle|\.write\(to:|"
                     r"UserDefaults|kAXTitle|\.post\(", clipboard)
assert not re.search(r"AF_INET|NSPasteboard|CGEvent|AXUIElement|Shell|\.sh\b|caffeinate|URLSession", machine + link)
assert sorted(re.findall(r'do shell script "([^"]+)" with administrator privileges', machine)) == [
    "/usr/bin/pmset -a disablesleep 0", "/usr/bin/pmset -a disablesleep 1"]
assert machine.count("BarChild.capture(") == 2
assert "options.activates = false" in machine and "options.promptsUserIfNeeded = false" in machine
assert not re.search(r"/bin/(ba)?sh|execv|posix_spawn|/usr/bin/open", machine)
assert "ServiceHost<" not in swift("apps/settings")
assert "NSPasteboard" not in swift("apps/settings") + swift("apps/keyboard-session")
assert "sameSigner: true" in link and "ProfileSnapshot.current().revision" in link
assert "DispatchSemaphore(value: 4)" in link and "hello.accepts(" in link
assert "io.halcyon.settings" in swift("integrations/bar-session")
# Restart asks first, with Cancel as the default, for both the key and the launcher.
restart = (root / "integrations/suite-link/Restart.swift").read_text()
assert "CFUserNotificationAlternateResponse" in restart and '"Cancel" as CFString, "Restart"' in restart
assert "RestartPrompt.confirm()" in swift("apps/keyboard-session") and "RestartPrompt.confirm()" in swift("apps/bar")
assert "kAERestart" not in swift("apps/keyboard-session") + swift("apps/bar")
assert "file-selection" not in swift("packages/input")
assert "withUniqueName" in swift("tests/services") and "NSPasteboard.general" not in swift("tests/services")

for app in ["input", "bar", "settings", "wm"]:
    binary = products / ("halcyon-" + app)
    subprocess.run(["codesign", "--verify", "--strict", binary], check=True)
    data = binary.read_bytes()
    for legacy in (b"sleep-mode.sh", b"desktop-startup.sh", b"start-tailscale.sh", b"restart-mac.sh",
                   b"chooser.applescript", b"click-open-panel-row.js", b"--arm-files", b"profiles/local/"):
        assert legacy not in data, (app, legacy)
    symbols = set(subprocess.check_output(["nm", "-u", binary], text=True).splitlines())
    assert ("_OBJC_CLASS_$_NSPasteboard" in symbols) == (app == "input")
    assert ("_IOPMAssertionCreateWithDescription" in symbols) == (app == "bar")
    if app in ("input", "settings", "bar"):
        assert "_CGEventPost" not in symbols and "_CGWarpMouseCursorPosition" not in symbols
        assert "_SecCodeCheckValidity" in symbols
print("PASS · separate owners, signed local scopes, fixed sleep actions and no legacy script clients")
