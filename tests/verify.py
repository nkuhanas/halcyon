"""Fast regression gates for the package graph and source boundaries. No desktop access."""
from pathlib import Path
import json
import re
import subprocess as sub

if not __debug__:
    raise RuntimeError("qualification requires assertions")
root = Path(__file__).resolve().parents[1]


def run(*args):
    return sub.run(args, check=True, cwd=root, capture_output=True, text=True, timeout=90).stdout


pkg = json.loads(run("xcrun", "swift", "package", "dump-package"))
assert not pkg["dependencies"] and pkg["swiftLanguageVersions"] == ["6"]
# A dependency for one platform only is written `target`, with its platforms.
targets = {t["name"]: {next(iter(d.values()))[0] for d in t["dependencies"]} for t in pkg["targets"]}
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
                    "HalcyonUI", "HalcyonEvents", "HalcyonNotifications", "Operations", "Scopes"},
    "InputChecks": {"SuiteModel", "KeyboardPolicy", "DesktopProfile", "PointerPolicy", "PointerSession", "SettingsUI", "HalcyonAppearance",
                    "HalcyonUI", "HalcyonEvents"},
    "HalcyonEvents": set(), "HalcyonActivity": {"HalcyonEvents"}, "ActivityRead": {"HalcyonActivity"},
    "ActivityTool": {"HalcyonEvents", "HalcyonActivity", "ActivityRead"}, "ActivityChecks": {"HalcyonEvents", "HalcyonActivity", "ActivityRead"},
    "CaptureMedia": set(), "CaptureUI": {"CaptureMedia", "HalcyonUI", "HalcyonAppearance"},
    "CaptureApp": {"SuiteModel", "FilesLink", "HalcyonEvents", "HalcyonActivity", "CaptureMedia", "CaptureUI", "HalcyonUI", "HalcyonAppearance", "DesktopProfile"},
    "CaptureChecks": {"SuiteModel", "CaptureMedia", "CaptureUI", "HalcyonUI", "HalcyonAppearance", "OfflineMetrics"},
    "MediaEditor": {"CaptureMedia", "HalcyonUI", "HalcyonAppearance"},
    "MediaApp": {"MediaEditor", "CaptureMedia", "CaptureUI", "HalcyonUI", "HalcyonAppearance", "HalcyonActivity", "DesktopProfile"},
    "MediaChecks": {"MediaEditor", "CaptureMedia", "HalcyonAppearance"},
    "DesktopProfile": set(), "ProfileTool": {"DesktopProfile", "OwnerDesktop"},
    "OwnerDesktop": {"DesktopCore", "WindowPlanner"},
    "WindowSession": {"KeyboardLink", "HalcyonActivity", "HalcyonAppearance", "HalcyonUI", "DesktopProfile", "OwnerDesktop", "DesktopCore", "WindowPlanner", "BarChild", "BarSession"},
    "WindowManager": {"WindowSession"},
    "WindowManagerChecks": {"DesktopProfile", "OwnerDesktop", "WindowPlanner", "DesktopCore", "WindowSession", "OfflineMetrics"},
    "WindowInventory": {"DesktopCore"},
    "BarChild": set(), "BarHardware": {"SuiteModel", "DesktopProfile", "NativeBar", "BarChild"},
    "LauncherCore": set(), "LauncherChecks": {"LauncherCore"},
    "Scopes": set(), "HalcyonCLI": {"Scopes", "Operations", "ProcessLaunch", "HalcyonAppearance", "DesktopProfile"}, "ProcessLaunch": {"Operations", "CLinux"}, "CLinux": set(), "Operations": {"Scopes", "CLinux"}, "Halcyond": {"Scopes", "Operations", "ProcessLaunch", "HalcyonActivity"}, "OperationsChecks": {"Operations", "ProcessLaunch", "Scopes", "CLinux"}, "ScopeChecks": {"Scopes"},
    "StatusBar": {"MachineServices", "SuiteModel", "SuiteLink", "LauncherCore", "Scopes", "FilesLink", "HalcyonNotifications", "HalcyonEvents", "HalcyonActivity", "DesktopProfile", "BarSession", "BarChild", "BarHardware", "BarMemory", "NativeBar", "HalcyonUI", "HalcyonAppearance", "SystemMeters"},
    "BarSession": {"BarChild"}, "BarMemory": {"HalcyonUI"},
    "BarChecks": {"SuiteModel", "BarSession", "BarChild", "BarHardware", "BarMemory", "NativeBar", "HalcyonUI", "HalcyonAppearance", "SystemMeters"},
    "HalcyonNotifications": {"HalcyonUI", "HalcyonAppearance", "HalcyonActivity", "HalcyonEvents"},
    "DesktopUIChecks": {"HalcyonUI", "HalcyonAppearance", "HalcyonActivity", "HalcyonEvents", "HalcyonNotifications", "OfflineMetrics"},
    "HalcyonUI": {"HalcyonAppearance"},
    "HalcyonAppearance": {"HalcyonEvents"}, "NativeBar": {"SuiteModel", "SystemMeters", "HalcyonUI", "HalcyonAppearance"},
    "SystemMeters": set(), "MeterChecks": {"SystemMeters", "BarChild"},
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
}
for path in (root / "packages/core").glob("*.swift"):
    assert not re.search(r"\bimport\s|\bAeroSpace\b", path.read_text()), path.name

# Review guardrails, not a proof of purity. Command vectors are independently compared
# with a language-neutral allowlist in the Swift executable.
for group in ["packages", "integrations"]:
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
        if path not in {root / "integrations/bar-child/Launch.swift", root / "integrations/process/Launch.swift"}:
            assert not re.search(r"\b(posix_spawn|kill|execve)\s*\(", text), path
print("PASS · dependency direction and source guards")
