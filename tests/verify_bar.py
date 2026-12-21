"""Independent source/graph checks, complementary to the R1 guards."""
import json
import re
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
package = json.loads(subprocess.check_output(["xcrun", "swift", "package", "dump-package"], cwd=root))
assert not package["dependencies"] and package["swiftLanguageVersions"] == ["6"]
targets = {t["name"]: {next(iter(d.values()))[0] for d in t["dependencies"]} for t in package["targets"]}
linked = {"StatusBar"}
while True:
    old = linked.copy()
    for name in old:
        linked.update(targets[name])
    if old == linked:
        break
assert linked == {"SuiteModel", "SuiteLink", "MachineServices", "FilesLink", "HalcyonNotifications", "DesktopProfile", "StatusBar", "HalcyonEvents", "HalcyonActivity", "BarSession", "BarChild", "BarHardware", "BarMemory",
                  "NativeBar", "HalcyonUI", "HalcyonAppearance", "SystemMeters", "LauncherCore", "Scopes"}, linked

legacy = re.compile(rb"aerospace|workspacereports|focus-workspace[.]sh|workspace-intent[.]sh|halcyon-wm-v1[.]guard", re.I)
for mode in ["debug", "release"]:
    image = (root / ".build" / mode / "halcyon-bar").read_bytes()
    assert not legacy.search(image), (mode, legacy.search(image))
for entry in package["targets"]:
    if entry["name"] in linked:
        for source in (root / entry["path"]).glob("*.swift"):
            assert not legacy.search(source.read_bytes()), source
clients = (root / "integrations/bar/Clients.swift").read_text()
assert "helper(" not in clients and "osascript" not in clients
assert not re.search("code/dotfiles|/projects/halcyon|arch-hyprland", clients)
assert "socket" not in clients and "Publication" not in clients
assert "NativeRail.Selection(" in (root / "apps/bar/Feed.swift").read_text()

# Review tripwires. Local click actions and native observation stay disjoint.
owner = (root / "apps/bar/Actions.swift").read_text()
assert set(re.findall(r"NSWorkspace\.shared\.(\w+)", owner)) == {"open", "openApplication"}
assert "Sound-Settings.extension" in owner and "Clients.tailscale" in owner
assert owner.count('appendingPathComponent("Applications/Halcyon Settings.app")') == 1
assert 'bundleIdentifier == "io.halcyon.settings"' in owner and 'self.details === card' in owner
assert owner.count("machine.accept(.setSleepDisabled") == 1 and owner.count("Audio.change(") == 1
surface = (root / "apps/bar/Surface.swift").read_text()
assert surface.count("CGWindowListCopyWindowInfo(") == 1
assert "CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(panel.windowNumber))" in surface
panel = (root / "packages/ui/Surface.swift").read_text()
assert ".nonactivatingPanel" in panel and "canBecomeMain: Bool { false }" in panel
assert "canBecomeKey: Bool { role.acceptsKeys }" in panel and "self == .selection || self == .prompt" in panel
assert "SurfacePanel(frame: display.rail, role: .rail)" in surface
panels = (root / "apps/bar/Panels.swift").read_text()
assert "case .primary: toggleDetails(source)" in panels and "case .secondary: toggleActivity(source)" in panels
assert "activity.stop()" in panels.split("private func fence() {")[1].split("}")[0]
assert "activity.stop()" in panels.split("private func didLock() {")[1].split("}")[0]
notices = (root / "apps/bar/Notifications.swift").read_text()
assert notices.count("Inbox(journal: .local)") == 1 and "role: .notice" in notices and "role: .popover" in notices
assert "NSApp.activate" not in notices and "io.halcyon.capture" in notices
# D56: the launcher's prompt panel is the one bar surface that takes keys. It never activates the bar.
launcher = (root / "apps/bar/Launcher.swift").read_text()
assert launcher.count("makeKeyAndOrderFront(") == 1 and "role: .prompt" in launcher and "NSPasteboard" not in launcher
# The supervisor fails a bar that owns focus. Only the open launcher panel is exempt, never activation or main.
assert "!launcher.engaged && (NSApp.isActive || NSApp.mainWindow != nil || NSApp.keyWindow != nil)" in panels
assert "health.ownsFocus = ownsFocus" in panels and "BarChild.now - closedAt < 2_000_000_000" in launcher
for group in ["apps/bar", "integrations/bar", "integrations/bar-session", "integrations/bar-child", "integrations/bar-memory",
              "packages/appearance", "packages/bar", "packages/ui", "packages/events", "packages/notifications"]:
    for path in (root / group).glob("*.swift"):
        text = path.read_text()
        assert not re.search(r"@unchecked|@preconcurrency|\b(?:NSAppleScript|CGEvent\w*|IOHID\w*|"
                             r"AXUIElement\w*|NSTask|Process|URLSession|CGDisplayCreateImage|"
                             r"SCStream|SCScreenshot\w*|dlopen|dlsym)\b|"
                             r"list-(windows|workspaces|monitors|apps)|--(reload|update|trigger)\b|"
                             r"addGlobalMonitor|addLocalMonitor|\.activate\(", text), path
        if path.name != "Launcher.swift" or group != "apps/bar":
            assert "makeKeyAndOrderFront" not in text, path
        assert "sketchybar" not in text.lower()
        if path.name != "Actions.swift":
            assert not re.search(r"NSWorkspace\.shared\.open|Clients\.toggleSleep\(|Audio\.change\(", text), path
        assert not re.search(r"NWListener|CFSocket|Darwin\.(?:bind|listen)\(", text), path
        if path == root / "integrations/bar-session/NativeRail.swift":
            assert text.count("proc_pidpath_audittoken(") == 1 and "LOCAL_PEERTOKEN" in text
            assert text.count("socket(") == text.count("socket(AF_UNIX, SOCK_STREAM, 0)") == 1
            assert "authenticate(fd, expecting: .writer)" in text and "SecCodeCheckValidity" in text
            assert not re.search(r"proc_signal|task_name_for_pid|\.terminate\(", text)
        elif path == root / "integrations/bar-memory/Termination.swift":
            assert text.count("proc_signal_with_audittoken(") == 1
            assert text.count("application.terminate()") == 1
            assert "TASK_AUDIT_TOKEN" in text and "proc_pidpath_audittoken" in text
        else:
            assert not re.search(r"\bsocket\(", text)
            assert not re.search(r"\b(?:proc_signal_with_audittoken|task_name_for_pid|"
                                 r"proc_pidpath_audittoken|application\.terminate)\(", text), path
        if group == "integrations/bar-memory":
            assert not re.search(r"\b(?:kill|killpg|task_for_pid|proc_terminate\w*|forceTerminate|"
                                 r"posix_spawn|execve|NSAppleEventDescriptor|Authorization\w+)\b|"
                                 r"CommandLine|UserDefaults|FileHandle|OSLog|\.write\(", text), path
        if path.name == "WindowNumbers.swift":
            assert text.count("CGWindowListCopyWindowInfo(") == 1
            assert "CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID)" in text
            assert set(re.findall(r"kCGWindow\w+", text)) == {"kCGWindowNumber", "kCGWindowOwnerPID"}
        elif path.name != "Surface.swift":
            assert "CGWindowList" not in text, path
print("PASS · native bar graph, owner controls, own-panel geometry, authenticated native rail and machine controls, no vendor reports, capture or global input")
