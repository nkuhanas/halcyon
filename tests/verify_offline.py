"""Cross-check the historical chord index and independent offline products.

No application run loop. All inputs and rendering stay in the fixture boundary.
"""
import hashlib
import json
from pathlib import Path
import re
import struct
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SCENES = {
    "workspace", "agent", "tree", "revoked", "compact", "detached", "reconnected",
    "success", "workflow", "partial", "gap", "palette", "providers", "fenced", "terminal", "verified", "conditions",
}
STATIC = {
    "close-window.sh": "window.close",
    "fullscreen --no-outer-gaps": "window.fullscreen",
    "layout floating tiling": "window.float",
    "solo-window.sh": "window.solo",
    "launch-window.sh terminal": "app.ghostty",
    "launch-filemanager.sh": "app.yazi",
    "launch-window.sh firefox": "app.firefox",
    "exec-and-forget open -a Obsidian": "app.obsidian",
}


def run(*argv):
    return subprocess.run(argv, check=True, cwd=ROOT, stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, timeout=90).stdout


def route(receiver):
    if receiver in STATIC:
        return STATIC[receiver]
    verb, arg = receiver.split(" ", 1)
    if verb == "focus":
        assert arg.endswith("; move-mouse window-force-center")
        arg = arg.split(";", 1)[0]  # Preserve direction. Do not emulate a pointer warp.
    name = {"focus-workspace.sh": "workspace", "move-window-to-workspace.sh": "send",
            "focus": "focus", "move-focused-window.sh": "move"}[verb]
    return f"{name}.{arg}"


def check_chords(binary):
    # Read the pinned generated reference only. No dotfiles or native receiver.
    index = (ROOT / "docs/discovery/evidence/reference.md").read_text()
    bindings = {}
    for line in index.partition("## First-match risks")[0].splitlines():
        parts = re.fullmatch(r"\| `([^`]+)` \| (.+) \| `([^`]+)` \|", line)
        if not parts:
            continue
        transport, positions, receiver = parts.groups()
        for physical in positions.split(", "):
            number, label = physical.split(" ", 1)
            assert number not in bindings
            bindings[number] = (label, transport, route(receiver))
    rows = json.loads(run(binary, "chords"))
    actual = {r["position"]: (r["label"], r["transport"], r["route"]) for r in rows}
    assert actual == bindings and len(actual) == len(rows) == 83
    assert len({r["route"] for r in rows}) == len({r["transport"] for r in rows}) == 56
    assert {r["position"] for r in rows if r["warning"]} == {"73", "74", "75", "76"}
    assert [(int(a), int(b)) for a, b in re.findall(
        r"^\| (\d+) \| (\d+) \|", index.partition("## First-match risks")[2].partition("## Coupling")[0], re.M
    )] == [(177, 179), (177, 180), (525, 533)]


def check_boundaries(folder):
    for name in ("halcyon-preview", "halcyon-plan-fixtures", "halcyon-desktop-check",
                 "halcyon-delegation-check", "halcyon-simulator-check"):
        exe = folder / name
        run("codesign", "--verify", "--strict", exe)
        symbols = run("xcrun", "nm", exe) + run("xcrun", "otool", "-L", exe)
        if name == "halcyon-preview":
            # ThemeSelection uses these two Foundation invalidation selectors.
            # Keep every other Observer symbol (including the Swift module)
            # subject to the same isolation check as the other binaries.
            allowed = {b"_objc_msgSend$addObserver:selector:name:object:suspensionBehavior:",
                       b"_objc_msgSend$removeObserver:name:object:"}
            symbols = b"\n".join(line for line in symbols.splitlines()
                                  if line.rpartition(b" ")[2] not in allowed)
        for forbidden in (
            b"BarTrial", b"SystemMeters", b"AeroSpaceReader", b"LocalSystem", b"Observer", b"Qualification", b"_posix_spawn",
            b"_AXUIElement", b"_CGEvent", b"_CGWindow", b"_CGConfigureDisplay", b"_SCStream",
            b"_NSWorkspace", b"_NSScreen", b"_socket", b"_execve", b"ScreenCaptureKit",
            b"_malloc_logger", b"_bench_begin",
        ):
            assert forbidden not in symbols, (name, forbidden)
        if name != "halcyon-preview":
            assert b"AppKit" not in symbols, name
    for folder in ("packages/delegation", "packages/simulator", "packages/offline"):
        for path in (ROOT / folder).glob("*.swift"):
            imports = set(re.findall(r"^\s*import\s+(\w+)", path.read_text(), re.M))
            allowed = {"DesktopCore"}
            if folder == "packages/offline":
                allowed.update({"WindowPlanner", "PlatformSimulator", "Delegation", "AppWorkflows"})
            assert imports <= allowed, (path, imports)
    for path in [*(ROOT / "apps/preview").glob("*.swift"), *(ROOT / "packages/presentation").glob("*.swift")]:
        code = path.read_text()
        assert not re.search(
            r"\b(Process|NSTask|CGEvent|NSScreen|SCStream|NSWorkspace|NSPasteboard|URLSession|"
            r"AXUIElement|posix_spawn|socket|dlopen|dlsym|addGlobalMonitorForEvents)\b", code), path
        if path.name != "Window.swift":
            assert "NSApplication.shared" not in code, path
            if path.name != "Rail.swift":
                assert not re.search(r"\bimport AppKit\b", code), path


def images(directory):
    results = {}
    for path in directory.glob("*.png"):
        png = path.read_bytes()
        assert png.startswith(b"\x89PNG\r\n\x1a\n") and b"IHDR" == png[12:16]
        pixels = struct.unpack(">II", png[16:24])
        assert pixels == ((1040, 660) if path.stem == "compact" else (1296, 784)), path
        results[path.stem] = hashlib.sha256(png).digest()
    assert set(results) == SCENES and len(set(results.values())) == len(SCENES)
    return results


def render(binary):
    with tempfile.TemporaryDirectory(dir=ROOT / ".build") as tmp:
        run(binary, "--render", tmp)
        return images(Path(tmp))


def main():
    if not __debug__:
        raise SystemExit("Run without -O so independent checks stay enabled")
    reference = None
    for mode in ("debug", "release"):
        folder = ROOT / ".build" / mode
        check_boundaries(folder)
        check_chords(folder / "halcyon-desktop-check")
        traces = tuple(run(folder / name, "trace")
                       for name in ("halcyon-delegation-check", "halcyon-desktop-check"))
        assert len(traces[0].splitlines()) >= 120 and traces[1].count(b"t120 editor=120/120 held=0 pending=0") == 2
        evidence = (traces, render(folder / "halcyon-preview"))
        if reference is None:
            reference = evidence
        else:
            assert evidence == reference, "debug/release traces or same-host render bytes differ"
    print("PASS · signed offline products, isolated graphs, 83 emissions → 56 routes, 4 unsupported")
    print(f"PASS · identical replay traces and {len(SCENES)} distinct synthetic PNGs across debug and release")
    # Fonts and rasterizers can change across OS releases. Same-host drift
    # between builds above is always an error. Report gallery drift by name.
    saved = images(ROOT / "docs/phases/Offline/renders")
    changed = sorted(name for name in saved if saved[name] != reference[1][name])
    if changed:
        print("REVIEW · reference PNG bytes differ from this host:", ", ".join(changed))
    else:
        print("PASS · all reference PNGs reproduced byte for byte")
    for name, trace in zip(("A7", "desktop"), traces):
        print(name, "trace sha256", hashlib.sha256(trace).hexdigest())


if __name__ == "__main__":
    main()
