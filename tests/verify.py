"""Fast regression gates. No desktop or AeroSpace access."""
from pathlib import Path
import json
import re
import subprocess as sub

if not __debug__:
    raise RuntimeError("qualification requires assertions")
root = Path(__file__).resolve().parents[1]


def run(*args):
    return sub.run(args, check=True, cwd=root, capture_output=True, text=True, timeout=90).stdout


# Compile the opt-in native comparator without executing it or sampling a display.
run("xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
    "-typecheck", "-warnings-as-errors", "tests/bench/ScreenOrder.swift")
pkg = json.loads(run("xcrun", "swift", "package", "dump-package"))
assert not pkg["dependencies"] and pkg["swiftLanguageVersions"] == ["6"]
targets = {t["name"]: {d["byName"][0] for d in t["dependencies"]} for t in pkg["targets"]}
assert targets == {
    "FilesLink": {"DesktopProfile"}, "FileDefaults": {"DesktopProfile"},
    "FileSession": {"DesktopCore", "AppWorkflows", "HalcyonAppearance", "DesktopProfile", "BarChild", "FileDefaults"},
    "FilesApp": {"FileSession", "FileDefaults", "DesktopProfile", "HalcyonActivity", "HalcyonAppearance"},
    "FilesChecks": {"FileSession", "FileDefaults", "DesktopProfile", "HalcyonAppearance", "AppWorkflows", "OfflineMetrics"},
    "SuiteModel": set(), "SuiteLink": {"SuiteModel", "BarSession", "DesktopProfile"},
    "MachineServices": {"BarSession", "SuiteModel", "SuiteLink", "BarHardware", "BarChild", "DesktopProfile",
                        "HalcyonActivity", "HalcyonEvents"},
    "ClipboardServices": {"SuiteModel", "SuiteLink", "HalcyonActivity", "HalcyonEvents"},
    "ServiceChecks": {"BarSession", "MachineServices", "ClipboardServices", "SuiteLink", "SuiteModel", "DesktopProfile"},
    "KeyboardLink": {"BarSession"}, "KeyboardPolicy": set(),
    "KeyboardSession": {"DesktopProfile", "KeyboardPolicy", "KeyboardLink", "PointerPolicy", "SuiteLink", "SuiteModel",
                        "ClipboardServices", "HalcyonEvents", "HalcyonActivity"},
    "KeyboardChecks": {"KeyboardSession", "KeyboardPolicy", "PointerPolicy", "KeyboardLink", "DesktopProfile"},
    "PointerPolicy": {"DesktopProfile", "KeyboardPolicy"},
    "PointerSession": {"KeyboardSession", "SuiteLink", "SuiteModel", "ClipboardServices", "DesktopProfile", "PointerPolicy", "HalcyonEvents", "HalcyonActivity"},
    "InputApp": {"PointerSession"},
    "SettingsUI": {"SuiteModel", "KeyboardPolicy", "DesktopProfile", "PointerPolicy", "HalcyonAppearance", "HalcyonUI"},
    "SettingsApp": {"SuiteLink", "SuiteModel", "KeyboardPolicy", "FileDefaults", "FilesLink", "DesktopProfile", "PointerPolicy", "SettingsUI", "HalcyonActivity", "HalcyonAppearance",
                    "HalcyonUI", "HalcyonEvents", "HalcyonNotifications"},
    "InputChecks": {"SuiteModel", "KeyboardPolicy", "DesktopProfile", "PointerPolicy", "PointerSession", "SettingsUI", "HalcyonAppearance",
                    "HalcyonUI", "HalcyonEvents"},
    "HalcyonEvents": set(), "HalcyonActivity": {"HalcyonEvents"}, "ActivityRead": {"HalcyonActivity"},
    "ActivityTool": {"HalcyonEvents", "HalcyonActivity", "ActivityRead"}, "ActivityChecks": {"HalcyonEvents", "HalcyonActivity", "ActivityRead"},
    "CaptureMedia": set(), "CaptureUI": {"CaptureMedia", "HalcyonUI", "HalcyonAppearance"},
    "CaptureApp": {"FilesLink", "HalcyonEvents", "HalcyonActivity", "CaptureMedia", "CaptureUI", "HalcyonUI", "HalcyonAppearance", "DesktopProfile"},
    "CaptureChecks": {"CaptureMedia", "CaptureUI", "HalcyonUI", "HalcyonAppearance", "OfflineMetrics"},
    "DesktopProfile": set(), "ProfileTool": {"DesktopProfile", "OwnerDesktop"},
    "OwnerDesktop": {"DesktopCore", "WindowPlanner"},
    "WindowSession": {"KeyboardLink", "HalcyonActivity", "HalcyonAppearance", "HalcyonUI", "DesktopProfile", "OwnerDesktop", "DesktopCore", "WindowPlanner", "WorkspaceReports", "BarChild", "BarSession"},
    "WindowManager": {"WindowSession"},
    "WindowManagerChecks": {"DesktopProfile", "OwnerDesktop", "WindowPlanner", "DesktopCore", "WindowSession", "WorkspaceReports", "OfflineMetrics"},
    "WindowInventory": {"DesktopCore"},
    "BarChild": set(), "BarHardware": {"SuiteModel", "DesktopProfile", "NativeBar", "BarChild"},
    "StatusBar": {"MachineServices", "SuiteModel", "FilesLink", "HalcyonNotifications", "HalcyonEvents", "HalcyonActivity", "DesktopProfile", "BarSession", "BarChild", "BarHardware", "BarMemory", "NativeBar", "HalcyonUI", "HalcyonAppearance", "SystemMeters"},
    "BarSession": {"BarChild"}, "BarMemory": {"HalcyonUI"},
    "BarChecks": {"SuiteModel", "BarSession", "BarChild", "BarTrial", "BarHardware", "BarMemory", "NativeBar", "HalcyonUI", "HalcyonAppearance", "SystemMeters", "WorkspaceReports"},
    "HalcyonNotifications": {"HalcyonUI", "HalcyonAppearance", "HalcyonActivity", "HalcyonEvents"},
    "DesktopUIChecks": {"HalcyonUI", "HalcyonAppearance", "HalcyonActivity", "HalcyonEvents", "HalcyonNotifications", "OfflineMetrics"},
    "HalcyonUI": {"HalcyonAppearance"},
    "HalcyonAppearance": {"HalcyonEvents"}, "NativeBar": {"SuiteModel", "SystemMeters", "HalcyonUI", "HalcyonAppearance"},
    "SystemMeters": set(), "BarTrial": {"SystemMeters", "BarChild"},
    "Meters": {"SystemMeters", "BarTrial"}, "MeterChecks": {"SystemMeters", "BarTrial"},
    "NativeObservation": {"WindowInventory", "DesktopCore", "SystemMeters"},
    "InventoryChecks": {"NativeObservation", "WindowInventory", "DesktopCore", "OfflineMetrics"},
    "ShadowPlanning": {"DesktopCore", "WindowInventory", "WindowPlanner"},
    "ShadowChecks": {"DesktopCore", "WindowInventory", "WindowPlanner", "ShadowPlanning", "OfflineMetrics"},
    "DesktopPresentation": {"DesktopProfile", "HalcyonAppearance", "OfflineDesktop", "DesktopCore", "WindowInventory", "WindowPlanner", "ShadowPlanning"},
    "ShadowDesktop": {"HalcyonActivity", "DesktopPresentation", "WindowInventory", "NativeObservation"},
    "OfflineMetrics": set(),
    "WindowPlanner": {"DesktopCore"},
    "PlannerFixtures": {"DesktopCore", "WindowPlanner"},
    "Delegation": {"DesktopCore"},
    "DelegationChecks": {"DesktopCore", "Delegation", "OfflineMetrics"},
    "PlatformSimulator": {"DesktopCore"},
    "SimulatorChecks": {"PlatformSimulator", "DesktopCore", "OfflineMetrics"},
    "DelegationIPCChecks": {"DesktopCore", "LocalSystem", "Delegation", "OfflineDesktop", "WindowPlanner",
                            "PlatformSimulator", "OfflineMetrics"},
    "AppWorkflows": {"DesktopCore"},
    "WorkflowChecks": {"DesktopCore", "AppWorkflows"},
    "OfflineDesktop": {"DesktopCore", "WindowPlanner", "Delegation", "PlatformSimulator", "AppWorkflows"},
    "DesktopChecks": {"OfflineDesktop", "DesktopCore", "WindowPlanner", "Delegation", "PlatformSimulator", "OfflineMetrics"},
    "DesktopPreview": {"HalcyonActivity", "DesktopPresentation", "OfflineDesktop", "OfflineMetrics", "DesktopCore",
                       "WindowInventory", "WindowPlanner", "ShadowPlanning"},
    "DesktopCore": set(), "LocalSystem": {"DesktopCore"},
    "Observer": {"DesktopCore", "LocalSystem"},
    "WorkspaceReports": {"DesktopCore"}, "AeroSpaceReader": {"DesktopCore", "LocalSystem", "WorkspaceReports"},
    "Halcyon": {"DesktopCore", "Observer", "AeroSpaceReader", "LocalSystem"},
    "Qualification": {"DesktopCore", "Observer", "AeroSpaceReader", "LocalSystem"}
}
for path in (root / "packages/core").glob("*.swift"):
    assert not re.search(r"\bimport\s|\bAeroSpace\b", path.read_text()), path.name

# Review guardrails, not a proof of purity. Command vectors are independently compared
# with a language-neutral allowlist in the Swift executable.
for group in ["apps/cli", "apps/meters", "packages", "integrations"]:
    for path in (root / group).rglob("*.swift"):
        text = path.read_text()
        if path == root / "integrations/bar/Hardware.swift":
            # The carrier reader inspects a local interface address family.
            # Only the exact comparison is permitted. It opens no socket.
            assert "getifaddrs(&head)" in text and not re.search(r"\b(socket|connect|bind|listen)\s*\(", text)
            text = text.replace("node.pointee.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET)", "")
        assert not re.search(r"\b(AF_INET6?|URLSession|NSAppleScript|CGEvent|IOHIDManager|"
                             r"Process|Shell|NSTask|dlopen|dlsym)\b|@unchecked|@preconcurrency", text), path
        if path == root / "packages/ui/Selector.swift":
            # The native marker follows Reduce Motion. Limit it to that
            # preference and its change observer. No process or app access.
            uses = re.findall(r"\bNSWorkspace(?:\.\w+)*", text)
            assert sorted(uses) == sorted([
                "NSWorkspace.shared.accessibilityDisplayShouldReduceMotion",
                "NSWorkspace.shared.notificationCenter.removeObserver",
                "NSWorkspace.shared.notificationCenter.addObserver",
                "NSWorkspace.accessibilityDisplayOptionsDidChangeNotification",
            ]), (path, uses)
            assert re.search(r"NSWorkspace\.shared\.notificationCenter\.addObserver\(self,\s*"
                             r"selector: #selector\(update\),\s*"
                             r"name: NSWorkspace\.accessibilityDisplayOptionsDidChangeNotification,\s*"
                             r"object: nil\)", text), path
        elif path == root / "integrations/machine/Startup.swift":
            assert set(re.findall(r"NSWorkspace\.shared\.(\w+)", text)) == {
                "notificationCenter", "urlForApplication", "openApplication"
            }
            assert "options.activates = false" in text and "options.promptsUserIfNeeded = false" in text
        elif path.parent == root / "integrations/clipboard":
            assert set(re.findall(r"NSWorkspace\.shared\.(\w+)", text)) <= {"frontmostApplication"}
        elif path != root / "integrations/native/NativeSources.swift":
            assert "NSWorkspace" not in text, path
        if path not in {root / "integrations/native/Accessibility.swift", root / "integrations/clipboard/OpenPanel.swift"}:
            assert "AXUIElement" not in text, path
        if path.parent == root / "integrations/native":
            # The single-value reader is limited to the focused window of an
            # app. Keep titles and other arbitrary attributes out of this path.
            single = re.findall(r"\bAXUIElementCopyAttributeValue\b[^\n]*", text)
            expected = ["AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value)"]
            assert single == (expected if path.name == "Accessibility.swift" else []), path
            assert set(re.findall(r"\bAX\w+", text)) <= {
                "AXError", "AXIsProcessTrusted", "AXObserver", "AXObserverAddNotification",
                "AXObserverCreate", "AXObserverGetRunLoopSource", "AXUIElement",
                "AXUIElementCopyAttributeValue", "AXUIElementCopyAttributeValues",
                "AXUIElementCopyMultipleAttributeValues",
                "AXUIElementCreateApplication", "AXUIElementGetPid", "AXUIElementGetTypeID",
                "AXUIElementSetMessagingTimeout", "AXValue", "AXValueGetTypeID", "AXValueGetValue",
            }, path
            assert set(re.findall(r"NSWorkspace\.shared\.(\w+)", text)) <= {
                "runningApplications", "notificationCenter"
            }, path
        if path == root / "integrations/bar-session/Supervisor.swift":
            assert "waitpid(child" in text
            text = text.replace("kill(child, SIGKILL)", "")
        if path not in {root / "integrations/aerospace/Launch.swift", root / "integrations/bar-child/Launch.swift"}:
            assert not re.search(r"\b(posix_spawn|kill|execve)\s*\(", text), path
nm = run("xcrun", "nm", ".build/release/halcyon")
for name in ["SuiteModel", "SuiteLink", "MachineServices", "ClipboardServices", "ServiceChecks",
             "KeyboardSession", "KeyboardPolicy", "KeyboardLink", "FilesLink", "FileSession", "FileDefaults", "FilesApp", "FilesChecks", "PointerPolicy", "PointerSession", "SettingsUI", "InputApp", "SettingsApp", "_CGEventTapCreate",
             "HalcyonNotifications", "DesktopUIChecks", "HalcyonUI", "HalcyonEvents", "HalcyonActivity", "CaptureMedia", "CaptureUI", "CaptureApp", "_CGRequestScreenCaptureAccess", "DesktopProfile", "ProfileTool", "OwnerDesktop", "WindowSession", "WindowManager", "_RegisterEventHotKey",
             "_AXUIElementSetAttributeValue", "WindowPlanner", "PlannerFixtures", "OfflineDesktop", "PlatformSimulator", "DelegationBroker",
             "ShadowPlanning", "ShadowChecks", "WindowInventory", "NativeObservation", "InventoryChecks", "HalcyonAppearance", "BarHardware", "BarChild", "BarMemory", "NativeBar", "StatusBar", "BarSession", "SystemMeters", "MeterChecks", "BarTrial", "6Meters",
             "AppWorkflows", "DelegationIPCChecks", "DesktopPreview", "DesktopPresentation", "ShadowDesktop",
             "OfflineMetrics", "Qualification", "LabPort", "measurePressure", "Injector", "syntheticEffect",
             "TimedPort", "fixtureWorker", "FiniteInput", "watchdogCase",
             "_proc_signal_with_audittoken", "_task_name_for_pid", "_CGEventPost", "_AXUIElementPerformAction", "_CGConfigureDisplayOrigin", "_SCStream"]:
    assert name not in nm, f"unexpected production symbol {name}"
assert "_posix_spawn" in nm
vectors = json.loads((root / "tests/fixtures/aerospace-read-profile.json").read_text())
assert vectors == {"version": ["--version"], "hints": ["subscribe", "focus-changed",
                  "focused-workspace-changed", "focused-monitor-changed", "window-detected"]}
# Only the two fixed read vectors are accepted. Scan for the prefix too so a
# newly added list verb cannot escape the individual binary-string checks.
for name in ["list-", "list-monitors", "list-windows", "list-workspaces"]:
    assert name.encode() not in (root/".build/release/halcyon").read_bytes()
    for group in ["apps/cli", "apps/meters", "packages", "integrations", "tests/bench"]:
        for path in (root / group).rglob("*"):
            if path.suffix in {".swift", ".py"}:
                assert name not in path.read_text(), "command that can trigger vendor layout"
print("PASS · dependency direction, read profile and production symbol guards")

measurements = run(".build/release/halcyon-check", "costs")
rows = list(map(json.loads, measurements.splitlines()))
assert len(rows) == 4
for level, data in enumerate(rows[:-1]):
    assert data["level"] == level and data["lookupNs"]["count"] == 4096
    if level == 0:
        assert data["lookupNs"]["p95"] <= 50_000 and data["lookupNs"]["p99"] <= 250_000
last = rows[-1]
assert last["obsoleteIssued"] == 0
assert last["preemptToLastInvalidationNs"]["p99"] <= 5_000_000
assert last["admissionNs"]["p95"] < 1_000_000 and last["admissionNs"]["p99"] <= 3_000_000
assert last["totals"]["unresolved"] == 0 and last["totals"]["offered"] == 153600
print(measurements, end="")
print("PASS · native lookup, pressure accounting, scheduling and intent invalidation")
