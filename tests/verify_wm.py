"""Check actual binaries, routes and command boundaries without opening an app."""
import json
from pathlib import Path
import re
import subprocess
import sys

from verify_offline import route

root = Path(__file__).resolve().parents[1]
folder = root / ".build" / sys.argv[1]


def run(*argv, expected=0):
    answer = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, timeout=30, cwd=root)
    assert answer.returncode == expected, (argv, answer.returncode, answer.stderr[:500])
    return answer.stdout.decode()


def dependencies(name):
    result = {name}
    while True:
        new = result.union(*(graph[key] for key in result))
        if new == result:
            return result
        result = new


manifest = json.loads(run("xcrun", "swift", "package", "dump-package"))
graph = {t["name"]: {next(iter(item.values()))[0] for item in t["dependencies"]} for t in manifest["targets"]}
assert dependencies("WindowManager") == {
    "WindowManager", "WindowSession", "HalcyonEvents", "HalcyonActivity", "OwnerDesktop", "DesktopCore", "WindowPlanner", "BarChild",
    "BarSession", "KeyboardLink", "DesktopProfile", "HalcyonUI", "HalcyonAppearance",
}
for name in ("StatusBar", "ShadowDesktop", "DesktopPreview", "PlannerFixtures"):
    assert not dependencies(name).intersection({"WindowSession", "OwnerDesktop", "WindowManager"})
for name in ("halcyon-wm", "halcyon-wm-check"):
    run("codesign", "--verify", "--strict", folder / name)
binary = folder / "halcyon-wm"
landing = (root / "apps/wm-session/Landing.swift").read_text()
outline = (root / "apps/wm-session/FocusDecoration.swift").read_text()
assert "surfaces.show(target.drawing, theme: themes.current, above: Int(target.window.alias)," in outline
assert outline.count("plane: observation.plane)") == 2
outline += (root / "apps/wm-session/OutlineSurfaces.swift").read_text()
assert "edge.panel.order(.above, relativeTo: window)" in outline
assert "ServerCut(atOrAbove: item.number)" in (session_path := root / "apps/wm-session/FocusOutline.swift").read_text()
# A mouse hold gates focus mutation separately from border observation.
controller = (session_path.parent / "Controller.swift").read_text()
delivery = controller.split("let current = route == .normal", 1)[1].split("if submitted {", 1)[0]
assert "pressedMouseButtons" not in delivery.split("let pressed", 1)[0]
assert "pressed: pressed" in delivery and "checkDrag(at:" in controller
assert "state.update(target, verified: observation.verified, now: now," in outline
reconcile = (session_path.parent / "Reconciliation.swift").read_text()
assert reconcile.index("let focus = FocusRead(") < reconcile.index("outline = OutlineObservation(") < reconcile.index(
    "guard focus == .reconcile, NSEvent.pressedMouseButtons == 0") < reconcile.index("try tx.notice(")
assert reconcile.index("guard CursorFocus.accepts(") < reconcile.index("try tx.notice(")
# A launch that ended or ran out of time must not hold a stream back until local control returns.
assert reconcile.index("retireEndedLaunch()") < reconcile.index("if !replacedStream(") < reconcile.index("try observeStream(")
assert "closeFocus = CloseFocus(after:" in reconcile and "try await keepCursorFocus(sequence)" in reconcile
close_focus = (session_path.parent / "CloseFocus.swift").read_text()
assert "try await follow(" in close_focus and "afterClose: pending" in close_focus
assert "reflow: removal.reflow" in reconcile and "reflow.sequence == desk.lastSequence" in close_focus
assert "guard closeFocus == nil, !closes.affects" in reconcile
assert "afterClose.covers(hover.window" in (session_path.parent / "Hover.swift").read_text()
assert not re.search(r"CGWarp|AXUIElement|activate\(|\.raise\(|Timer\(", close_focus)
assert "topology.pointer()?.display == display" in controller
stream = (session_path.parent / "Stream.swift").read_text()
assert "tree.members.count == 1" in stream and "tx.tileStream(" in stream and "item.ownsFocus()" in stream
binding = stream.split("private func bindStream", 1)[1]
assert "tx.bindVideo(" in binding and "self.foreground == pid" in binding and "self.activation == epoch" in binding
assert "ownsFocus()" not in binding and "tx.apply(" not in binding and "tx.tileStream" not in binding
passive = (session_path.parent / "Transactions.swift").read_text().split("package func bindVideo", 1)[1].split("package func rejoin", 1)[0]
assert passive.count("port.read(") == 2 and "next.reattach(" in passive
assert not re.search(r"(?:submit|perform|apply|focus|raise)\(", passive)
assert not re.search(r"CGWarp|AXUIElement|\.activate\(|\.raise\(|requestClose|Timer\(", stream)
assert "foreground: role" in controller and "observedStream: observedStream" in controller
assert ".optionOnScreenAboveWindow, .optionIncludingWindow" in (session_path.parent / "ServerCut.swift").read_text()
assert not re.search(r"orderFront|becomeKey|makeKey|\.activate\(|AXUIElement|Timer\(|CGWindowList", outline)
assert all(label not in binary.read_bytes() for label in (b"Open Ghostty", b"Browse with Yazi"))
assert not re.search(r"NSButton|NSTextField|addSubview|\.titled", landing)
assert all(token in landing for token in (".borderless", "ignoresMouseEvents = true", "backgroundColor = .clear",
                                           "hasShadow = false", "isOpaque = false", "canBecomeKey: Bool { true }"))
symbols = run("xcrun", "nm", "-u", binary)
for symbol in ("_AXUIElementSetAttributeValue",
               "_AXUIElementCopyMultipleAttributeValues", "_CGWindowListCopyWindowInfo", "_waitpid", "_flock",
               "_CGWarpMouseCursorPosition"):
    assert symbol in symbols, symbol
for symbol in ("_CGEventPost", "_CGEventCreateMouseEvent", "_CGAssociateMouseAndMouseCursorPosition",
               "_CGDisplayMoveCursorToPoint", "_AXIsProcessTrustedWithOptions", "_SCStream",
               "_CGWindowListCreateImage", "_CGDisplayCreateImage", "_CGConfigureDisplay",
               "_task_for_pid", "_proc_terminate", "_NSAppleScript", "_CGEventTapCreate",
               "_RegisterEventHotKey", "_InstallEventHandler"):
    assert symbol not in symbols, symbol
for name in ("halcyon-bar", "halcyon-shadow", "halcyon-preview", "halcyon-capture"):
    symbols = run("xcrun", "nm", "-u", folder / name)
    assert all(s not in symbols for s in ("_RegisterEventHotKey", "_AXUIElementSetAttributeValue",
                                          "_AXUIElementPerformAction", "_CGWarpMouseCursorPosition",
                                          "_CGDisplayMoveCursorToPoint", "_CGEventPost"))
run(binary, "help")
for args in [[], ["trial", "5"], ["trial", "5", "--stats"], ["prove"], ["restore"], ["rollback"], ["login"], ["login-check"], ["trial"], ["trial", "0"], ["trial", "301"], ["trial", "10", "more"], ["prove", "5"],
             ["enable", "off"], ["run", "arbitrary"], ["baseline", "5", "--stats"], ["trial", "0", "--stats"],
             ["trial", "5", "--stats", "--more"], ["restore", "--stats"], ["trial", "-1"], ["--help"],
             ["check"], ["rehearse"], ["baseline", "30"]]:
    run(binary, *args, expected=64)
for args in [["trial", "5"], ["prove"], ["restore"], ["rollback"], ["check"], ["rehearse"], ["baseline", "30"]]:
    run(root / "tools/wm.sh", *args, expected=64)

# A blocking guardian cannot own the AppKit screen list. The fresh worker
# validates it against Quartz before announcing readiness, on arm, and
# immediately before the authenticated rail becomes available.
session = root / "apps/wm-session"
login = (session / "Login.swift").read_text().split("private static func session(", 1)[1]
assert not re.search(r"\b(?:preflight|DisplayCut)\(", login.split("\nextension WindowSession", 1)[0])
worker = (session / "Controller.swift").read_text().split("func run() async", 1)[1].split("private func attachRail", 1)[0]
offset = 0
for step in ["WindowSession.eligible(resuming: true)", "executor.prepare()", "executor.waitForRelease()",
             "WindowSession.eligible(resuming: true)", "topology.confirmCurrent()", "KeyboardServer(snapshot)",
             "executor.start()", "topology.confirmCurrent()", "try attachRail(", "Wire.report(.active)"]:
    offset = worker.index(step, offset) + len(step)
print("PASS · fresh controller owns the native screen cut, eligibility, Input listener and rail fences")

reference = (root / "docs/discovery/evidence/reference.md").read_text().partition("## First-match risks")[0]
expected = {}
positions = set()
for line in reference.splitlines():
    match = re.fullmatch(r"\| `([^`]+)` \| (.+) \| `([^`]+)` \|", line)
    if match:
        chord, keys, receiver = match.groups()
        expected[chord] = route(receiver)
        positions.update(s.split(" ")[0] for s in keys.split(", "))
# Every historical receiver stays available. Never read an installed or private profile.
reference_profile = json.loads((root / "profiles/example.json").read_bytes())
reference_profile.update(banks=[list(range(1, 11)), list(range(11, 21))], firefoxProfile="fixture")
available = subprocess.run([folder / "halcyon-wm-check", "routes"], input=json.dumps(reference_profile),
                           text=True, capture_output=True, timeout=10, check=True).stdout.split()
receivers = set(expected.values())
assert len(expected) == len(receivers) == 56 and len(positions) == 83
assert len(available) == 63 and receivers < set(available)
assert {r for r in available if not r.startswith(("nudge.", "launcher.", "app.halcyon"))} == receivers
pure = root / "packages/wm"
for path in pure.glob("*.swift"):
    source = path.read_text()
    assert set(re.findall(r"^import (.*)$", source, re.M)) <= {"DesktopCore", "WindowPlanner"}
    assert not re.search(r"\b(NSApp|NSWorkspace|DispatchQueue|CGEvent|Foundation|Task|Process|AXUIElement)\b", source)
# A single explicit workspace-selection effect. A settled repeat can
# transfer the cursor but must leave the outline and focus alone.
key = controller.split("private func input(", 1)[1].split("private func pump(", 1)[0]
assert key.index("requests.offer(") < key.index("if slot != railState?.selected") < key.index("decoration?.clear()")
assert "decoration?.invalidate()" in key and "role == .local && NSEvent.pressedMouseButtons == 0" in key
assert controller.count("transfer.commit(") == 1 and "latest: requests.intent, allowed: cursorIntent" in controller
unchanged = controller.split("case .unchanged:", 1)[1].split("case .applied", 1)[0]
assert "unchanged: true" in unchanged and not re.search(r"accept\(|decoration|schedule|landing", unchanged)
dispatch = (session / "OwnerActions.swift").read_text().split("func dispatch(", 1)[1].split("private func command(", 1)[0]
assert dispatch.index("tx.repeatsSelection") < dispatch.index("try command(") < dispatch.index("WorkspaceCursor(")
assert "reply.navigationVerified" in dispatch and "!frames.hasStream(" in dispatch and "frames.authorized()" in dispatch
for path in session.glob("*.swift"):
    source = path.read_text()
    if path.name == "Reattachment.swift":
        assert source.count('dlsym(process, "_AXUIElementGetWindow")') == 1
        assert source.count("dlopen(nil, RTLD_LAZY | RTLD_LOCAL)") == 1
        assert not re.search(r"AXUIElement(?:Set|Perform)|CGWarp|@_silgen_name", source)
    elif path.name == "QuietFocus.swift":
        # The owner approved exactly these calls, for a workspace with a float.
        assert re.findall(r'dlsym\(process, "(\w+)"\)', source) == [
            "GetProcessForPID", "_SLPSSetFrontProcessWithOptions", "SLPSPostEventRecordTo"]
        assert source.count("dlsym(") == 3 and source.count("dlopen(nil, RTLD_LAZY | RTLD_LOCAL)") == 1
        assert not re.search(r"AXUIElement|@_silgen_name", source)
    else:
        assert not re.search(r"_AXUIElementGetWindow|dlsym\(|dlopen\(|RestartWindowNumber|ElementNumber\b", source), path
    if path.name == "NativeLedger.swift":
        assert source.index("catch WMFailure.ambiguous") < source.index("NativeWindow.reattach(")
        assert "home.observed.frame == row.frame" in source and "home.birth == life.birth" in source
    else:
        assert "NativeWindow.reattach(" not in source, path
    if path.name == "FloatingOrder.swift":
        assert "QuietFocus.available, floatOrder.quiet(" in source
        # How long ago the owner clicked or typed. A time, never a key.
        for allowed in ("CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)",
                        "[CGEventType] = [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseUp]"):
            assert source.count(allowed) == 1
            source = source.replace(allowed, "")
    elif path.name != "QuietFocus.swift":
        assert not re.search(r"\bQuietFocus\b", source), path
    if path.name == "WorkspaceCursor.swift":
        allowed = "CGWarpMouseCursorPosition(CGPoint(x: x, y: y)) == .success"
        assert source.count(allowed) == 1
        assert "topology.validate()" in source and "local, buttons == 0" in source
        source = source.replace(allowed, "")
    assert not re.search(r"list-\w|runLight|@unchecked|@preconcurrency|AXIsProcessTrustedWithOptions|"
                         r"CGEvent|CGWarp|NSAppleScript|NSPasteboard|IOHID|forceTerminate|\bProcess\(", source), path
    assert not re.search(r"AF_INET|PF_INET|URLSession|NWListener|CFSocket|\bsocket\(", source), path
    if path.name == "RailServer.swift":
        assert source.count("Darwin.bind(") == source.count("Darwin.listen(") == 1
        assert "RailEndpoint.authenticate(fd, expecting: .bar)" in source
        assert "RailEndpoint.openSocket()" in source and "RailEndpoint.path()" in source
    elif path.name == "KeyboardServer.swift":
        assert source.count("KeyChannel.listen()") == source.count("KeyChannel.accept(fd)") == 1
        assert not re.search(r"\b(?:bind|listen)\(", source.replace("KeyChannel.listen()", ""))
        assert "profile.keyboardEnrolled" in source and "fence?.check(" in source
        assert "offer(command)" in source and "request.route" in source
    else:
        assert not re.search(r"\b(?:bind|listen)\(", source), path
    if path.name != "Processes.swift":
        assert not re.search(r"\bkill\(", source), path
    if path.name != "Accessibility.swift":
        assert not re.search(r"AXUIElement(SetAttributeValue|PerformAction)\(", source), path
    # The owner's one exception: the close chord quits Steam, whose windows cannot be closed.
    if path.name == "Accessibility.swift":
        allowed = "steam.terminate()"
        assert source.count(allowed) == 1 and source.count("WindowOwner.steam(drawing: application)") == 1
        assert 'withBundleIdentifier: "com.valvesoftware.steam").first' in source
        source = source.replace(allowed, "")
    assert ".terminate(" not in source
    if path.name == "Entry.swift":
        assert source.count("BarChild.capture(") == 1
        assert 'BarChild.capture("/bin/launchctl", ["kickstart", "gui/\\(getuid())/io.halcyon.wm"]' in source
    else:
        assert "BarChild.capture" not in source
    assert "openBackup" not in source and "Restore AeroSpace" not in source
    assert '["enable", "on"]' not in source and '"/usr/bin/open"' not in source
link = (root / "integrations/keyboard-link/Commands.swift").read_text()
assert link.count("Darwin.bind(") == link.count("Darwin.listen(") == 1
assert not re.search(r"\bsocket\(|AF_INET|NWListener|URLSession|CGEvent|NSAppleScript|AXUIElement", link)
assert link.count("sameSigner: true") == 2 and "expecting: .input" in link and "expecting: .writer" in link
assert '["enable", "on"]' not in binary.read_text(errors="ignore")
print("PASS · isolated binaries, fixed command vocabulary, 83 reference emissions → 56 receivers still available, one scoped cursor transfer, no event injection")
