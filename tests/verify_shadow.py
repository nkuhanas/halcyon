"""Independent checks of the real products. Never enter an application run loop."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SCENES = {
    "shadow-source", "shadow-split", "shadow-refusal", "shadow-evidence", "shadow-neighbors",
    "shadow-secondary", "shadow-displays", "shadow-providers", "shadow-plan", "shadow-compact",
    "agent-holds", "agent-fenced", "agent-new-work", "agent-pending", "agent-scope",
}
# Imported entry points, independent of source spelling and module boundaries.
READERS = set("""
_AXIsProcessTrusted _AXObserverAddNotification _AXObserverCreate _AXObserverGetRunLoopSource
_AXUIElementCopyAttributeValue _AXUIElementCopyAttributeValues _AXUIElementCopyMultipleAttributeValues _AXUIElementCreateApplication
_AXUIElementGetPid _AXUIElementGetTypeID _AXUIElementSetMessagingTimeout _AXValueGetTypeID
_AXValueGetValue _CGDisplayBounds _CGDisplayIsBuiltin _CGDisplayIsInMirrorSet _CGDisplayIsMain
_CGWindowListCopyWindowInfo
""".split())
FORBIDDEN = re.compile(
    r"\b(?:AF_INET6?|NSAppleScript|NSPasteboard|NSRunningApplication|URLSession|NWListener|NWConnection|"
    r"CGEvent\w*|ScreenCaptureKit|SCStream|CFMessagePort|IOHIDManager|Process|NSTask|NSXPCConnection|"
    r"NSWorkspaceOpenConfiguration|addGlobalMonitorForEvents|AXIsProcessTrustedWithOptions|"
    r"AXUIElementPerformAction|AXUIElementSetAttributeValue|AXUIElementPostKeyboardEvent|"
    r"CGRequest\w*|CGWindowListCreateImage\w*|CGConfigure\w*|CGDisplay\w*Capture\w*|kCGWindowName|"
    r"kAXTitleAttribute|posix_spawn|system|popen|socket|connect|execve|kill|dlopen|dlsym)\b"
    r"(?=\s*\(|\s*\.|\.self|\s*:)|\.(?:activate|unhide|terminate|launchApplication|openApplication)\s*\("
)


def run(*args, expected=0):
    result = subprocess.run(args, cwd=ROOT, capture_output=True, stdin=subprocess.DEVNULL, timeout=120)
    if result.returncode != expected:
        raise RuntimeError(f"{Path(args[0]).name} returned {result.returncode} · {result.stderr[-600:]!r}")
    return result.stdout


def check_sources():
    for folder in ("packages/shadow", "packages/inventory", "packages/presentation", "integrations/native",
                   "apps/shadow", "apps/preview", "packages/workflows"):
        for path in (ROOT / folder).rglob("*.swift"):
            source = path.read_text()
            reviewed = source
            if path == ROOT / "packages/presentation/Window.swift":
                reviewed = reviewed.replace("#selector(NSApplication.terminate(_:))", "")
            if path == ROOT / "integrations/native/NativeSession.swift":
                reviewed = reviewed.replace("timer.activate()", "")
            forbidden = FORBIDDEN.search(reviewed)
            assert not forbidden, (path, forbidden.group())
            assert not re.search(r"@unchecked|@preconcurrency|list-|NSSelectorFromString|NSClassFromString", source), path
            if folder == "integrations/native":
                assert not re.search(r"print\(|\.write\(|NSUserDefaults|UserDefaults|InventoryFixture", source), path
                assert "kAXFocusedAttribute" not in source, "AXFocused identifies an element, not app window focus"
            if folder in {"packages/inventory", "packages/shadow", "packages/workflows"}:
                imports = set(re.findall(r"^\s*import\s+(\w+)", source, re.M))
                allowed = {"DesktopCore"}
                if folder == "packages/shadow":
                    allowed.update({"WindowInventory", "WindowPlanner"})
                if folder == "packages/workflows":
                    allowed.add("Foundation")
                assert imports <= allowed, (path, imports)
    for sample in ("AXUIElementSetAttributeValue(a,b,c)", "CGEventPost(x)", "SCStream()",
                   "workspace.openApplication(at: url)", "socket(AF_INET, 0, 0)", "CGWindowListCreateImage(x)"):
        assert FORBIDDEN.search(sample), sample


def check_products(folder):
    for name in ("shadow", "preview", "shadow-check", "workflows-check", "inventory-check", "delegation-ipc-check"):
        exe = folder / ("halcyon-" + name)
        run("codesign", "--verify", "--strict", exe)
        imported = set(run("xcrun", "nm", "-uj", exe).decode().splitlines())
        readers = {s for s in imported if s.startswith(("_AX", "_CGWindow", "_CGDisplay", "_CGEvent",
                                                       "_CGConfigure", "_CGRequest", "_CGPreflight"))}
        assert readers == (READERS if name in {"shadow", "inventory-check"} else set()), (name, readers)
        linked = run("xcrun", "nm", exe) + run("xcrun", "otool", "-L", exe)
        for bad in [b"AeroSpaceReader", b"ScreenCaptureKit", b"_SCStream", b"_NSPasteboard", b"CGVirtualDisplay"]:
            assert bad not in linked, (name, bad)
        if name != "delegation-ipc-check":
            for bad in (b"LocalSystem", b"DelegationIPCChecks", b"_socket", b"_posix_spawn", b"_execve", b"_kill"):
                assert bad not in linked, (name, bad)
        else:
            assert {"_socket", "_socketpair", "_bind"} <= imported
        if name in {"delegation-ipc-check", "shadow-check", "workflows-check", "preview"}:
            assert b"NativeObservation" not in linked
        if name in {"delegation-ipc-check", "shadow-check", "workflows-check"}:
            assert b"AppKit" not in linked
        if name == "inventory-check":
            assert not any(x in linked for x in (b"OfflineDesktop", b"PlatformSimulator", b"DelegationBroker"))
    # Neither a default launch nor a command-line mode can opt into observation.
    exe = folder / "halcyon-shadow"
    assert run(exe) == b"usage: halcyon-shadow --window\n"
    for option in ("--fresh", "--observe", "--apply", "--capture", "--shadow"):
        assert run(exe, option, expected=64).startswith(b"usage:")


def check_inputs(trace):
    rows = list(map(json.loads, trace.splitlines()))
    assert len(rows) == 600
    names = ("Workspace", "Revocation", "Success", "App workflows", "Recovery")
    for i, label in enumerate(names):
        for t in range(1, 121):
            row = rows[i * 120 + t - 1]
            assert (row["scenario"], row["turn"]) == (label, t)
            expected = t if i in (1, 2) else min(t, 4) if i == 3 else 0
            assert row["attempted"] == row["delivered"] == expected, row
            assert row["withheld"] == row["superseded"] == 0, row
            issued = row["outcomes"]
            for key, status in [("unknown", "effectUnknown"), ("cancelled", "cancelled"), ("verified", "verified")]:
                assert row[key] == issued.count(status)
            assert row["outstanding"] == issued.count("queued") + issued.count("issued")
            if i == 1:
                if 22 <= t < 26:
                    assert row["outstanding"] == 2
                if t >= 26:
                    assert issued == ["verified", "effectUnknown", "cancelled"]
                    assert row["quarantined"] == int(t < 61)
            if t == 120:
                assert row["outstanding"] == row["quarantined"] == 0


def check_ipc(trace):
    by_turn = {}
    for line in trace.decode().splitlines():
        if line.startswith("PASS "):
            continue
        fields = dict(item.split("=") for item in line.split())
        t = int(fields.pop("turn"))
        assert int(fields.pop("delivered")) == t and t not in by_turn
        by_turn[t] = fields
    assert by_turn[22]["unresolved"] == "2"
    for t in (26, 28, 40, 54):
        assert by_turn[t] == dict(widget="false", unresolved="0", quarantine="1",
                                  receipts="verified,effectUnknown,cancelled")
    assert by_turn[61]["quarantine"] == "0" and by_turn[61]["widget"] == "true"
    assert by_turn[62]["receipts"] == "verified,effectUnknown,cancelled,verified"
    assert by_turn[120] == dict(widget="false", unresolved="0", quarantine="0",
                                receipts="verified,effectUnknown,cancelled,verified,verified,cancelled")


def render(directory, binary):
    run(binary, "--render-shadow", directory)
    pictures = {}
    for path in directory.glob("*.png"):
        data = path.read_bytes()
        assert data.startswith(b"\x89PNG\r\n\x1a\n") and data[12:16] == b"IHDR"
        size = struct.unpack(">II", data[16:24])
        assert size == ((1040, 660) if path.stem == "shadow-compact" else (1296, 784))
        pictures[path.stem] = hashlib.sha256(data).digest()
    assert set(pictures) == SCENES and len(set(pictures.values())) == len(SCENES)
    return pictures


def main():
    if not __debug__:
        raise SystemExit("Use ordinary Python with assertions enabled.")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--export", type=Path, help="new directory for synthetic release renders and traces")
    export = parser.parse_args().export
    check_sources()
    reference = None
    for mode in ("debug", "release"):
        folder = ROOT / ".build" / mode
        check_products(folder)
        traces = {
            "desktop.jsonl": run(folder / "halcyon-desktop-check", "trace-json"),
            "delegation.txt": run(folder / "halcyon-delegation-ipc-check", "trace"),
            "split.txt": run(folder / "halcyon-shadow-check", "trace"),
        }
        check_inputs(traces["desktop.jsonl"])
        check_ipc(traces["delegation.txt"])
        assert b"H 1/2 (W1, W2)" in traces["split.txt"] and b"WITHHELD" in traces["split.txt"]
        with tempfile.TemporaryDirectory(dir=ROOT / ".build") as tmp:
            here = Path(tmp)
            images = render(here, folder / "halcyon-preview")
            if reference is None:
                reference = traces, images
                continue
            assert reference == (traces, images), "different debug and release traces or pixels"
            if export:
                export.mkdir(parents=True, exist_ok=False)
                (export / "renders").mkdir()
                for name, data in traces.items():
                    (export / name).write_bytes(data)
                for path in here.glob("*.png"):
                    (export / "renders" / path.name).write_bytes(path.read_bytes())
    print("PASS · separate native, pure planner, IPC, workflow, passive CLI and offline graphs")
    print("PASS · 600 input records, four-process recovery, split refusal and 15 same-host PNGs across both builds")
    archive = ROOT / "docs/phases/Shadow/evidence"
    if archive.exists():
        for name, data in traces.items():
            assert (archive / name).read_bytes() == data, f"archived trace drift for {name}"
        changed = sorted(name for name, digest in images.items()
                         if hashlib.sha256((archive / f"renders/{name}.png").read_bytes()).digest() != digest)
        if changed:
            print("REVIEW · host rasterizer differs from the archived synthetic PNGs:", ", ".join(changed))
        else:
            print("PASS · synthetic gallery reproduced exactly")


if __name__ == "__main__":
    main()
