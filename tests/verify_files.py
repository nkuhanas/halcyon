"""Review the built boundaries and generated palette without any live sessions."""
import json
from pathlib import Path
import re
import subprocess as sub
import sys
import tomllib

if not __debug__:
    raise RuntimeError("assertions required")
assert sys.argv[1:] in (["debug"], ["release"])
build = Path(".build") / sys.argv[1]


def run(*command):
    return sub.check_output(command, stderr=sub.PIPE, timeout=20)


package = json.loads(run("xcrun", "swift", "package", "dump-package"))
graph = {entry["name"]: {next(iter(dep.values()))[0] for dep in entry["dependencies"]} for entry in package["targets"]}


def links(name):
    closed = {name}
    while more := {dep for target in closed for dep in graph[target]} - closed:
        closed |= more
    return closed


assert links("FilesApp") == {"FilesApp", "FileSession", "FileDefaults", "DesktopProfile", "HalcyonActivity",
                              "DesktopCore", "AppWorkflows", "HalcyonAppearance", "HalcyonEvents", "BarChild"}
for app in ("DesktopPreview", "ShadowDesktop", "StatusBar", "CaptureApp", "SettingsApp", "WindowManager"):
    assert not links(app).intersection({"FileSession", "FilesApp", "FilesChecks"})
for app in ("CaptureApp", "StatusBar", "WindowManager", "FilesLink"):
    assert "FileDefaults" not in links(app)
binary = build / "halcyon-files"
assert run(binary, "--help").startswith(b"Halcyon Files\n")
for refused in (["status"], ["host", "home"], ["folder-default"], ["theme"]):
    assert sub.run([binary, *refused], capture_output=True, timeout=5).returncode == 75
sub.run(["codesign", "--verify", "--strict", binary], check=True)
symbols = run("nm", "-u", binary).decode()
for name in ("_AXUIElement", "_CGEvent", "_SCStream", "_CGRequestScreenCapture", "_RegisterEventHotKey",
             "_NSAppleScript", "_listen", "_system\n", "_popen", "_SCShareableContent", "_CGDisplayCreateImage"):
    assert name not in symbols, name
assert "_posix_spawn" in symbols and "_execv" in symbols
source = "\n".join(p.read_text() for folder in ["files", "files-session", "file-defaults", "files-link"]
                   for p in Path("apps", folder).glob("*.swift"))
assert not re.search(r"NSAppleScript|LSSetDefault|LSHandlers|/bin/(ba|z)?sh|\.writeObjects\(|CGEventPost|\.clearContents\(", source)
assert source.count('"NSFileViewer"') == 1 and "CFPreferencesSetValue" not in source
settings = Path("apps/settings/FilesSettings.swift").read_text()
assert settings.count("CFPreferencesSetValue(") == 1 and "case .viewer(let enabled):" in settings
assert "current == .system && FileDefaults.installed" in settings and "current == .halcyon" in settings
assert "RevealEvent.urls(direct)" in source and "kAEMakeObjectsVisible" in source
assert "NSPasteboard.general.changeCount" in source and "board.name != .general" in source
assert "receiver.paletteOnly" in source and "where !entry.paletteOnly" in source
assert "NSWorkspace.shared.open([url], withApplicationAt: app" in source
assert "SessionGetInfo" in source and "target.check()" in source
assert set(re.findall(r'\["emit-to", String\(receiver.id\), "([^"]+)"', source)) == {"tab_create", "reveal", "app:theme"}
assert "terminal" not in Path("apps/files-link/FilesLink.swift").read_text()
assert not re.search(r"YaziClient|\.setDefaultApplication\(", Path("apps/capture/Controller.swift").read_text())
controller = Path("apps/capture/Controller.swift").read_text()
assert "{ try await FilesLink.show($0) }" in controller and "try await send(saved.file)" in controller
for palette, accent, blue in (("poimandres-storm", "#5de4c7", "#89ddff"), ("ivory", "#195d4f", "#115777"),
                              ("catppuccin-mocha", "#a6e3a1", "#89b4fa")):
    theme = tomllib.loads(run(build / "halcyon-files-check", "palette", palette).decode())
    assert theme["halcyon"]["palette"] == palette
    assert theme["tabs"]["active"]["bg"] == theme["indicator"]["current"]["bg"] == accent
    assert theme["mgr"]["cwd"]["fg"] == accent and theme["mode"]["normal_main"]["bg"] == blue
    assert theme["indicator"]["current"]["fg"] != accent
    assert theme["status"]["perm_type"]["fg"] == blue and theme["git"]["staged"]["fg"] == accent
    assert theme["git"]["deleted"] == theme["status"]["perm_write"]
    assert theme["app"]["overall"]["bg"] == ("#e1ddc9" if palette == "ivory" else "reset")
    assert not theme.get("flavor") and len(theme["filetype"]["rules"]) >= 9
print("PASS · signed executable, folder-only default boundary, isolated UI clients and three generated Yazi palettes")
