"""Opt-in Mac test for the audited Yazi build. Uses private PTYs, XDG paths and DDS."""
from contextlib import ExitStack
import fcntl
import json
import os
from pathlib import Path
import pty
import queue
import struct
import sys
import subprocess
import tempfile
import termios
import threading
import time

YAZI = "/opt/homebrew/bin/yazi"
YA = "/opt/homebrew/bin/ya"


def stop(proc):
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(1)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def drain(master):
    # A stopped PTY writer can stall the UI even while DDS accepts messages.
    try:
        while data := os.read(master, 32768):
            if b"\x1b[6n" in data:
                os.write(master, b"\x1b[1;1R")
            if b"\x1b[c" in data:
                os.write(master, b"\x1b[?1;2c")
    except OSError:
        pass


def check(ok, msg):
    if not ok:
        raise RuntimeError(msg)


def run(root, stack):
    work = root / "synthetic" / "files"
    work.mkdir(parents=True)
    start = work / "start"
    dest = work / "new place"
    other = work / "other"
    for path in [start, dest, other]:
        path.mkdir()
    chosen = other / "2 title, sample.txt"
    for path in [dest / "one.txt", other / "1.txt", chosen]:
        path.write_text("synthetic")
    env = {
        "HOME": str(root), "TMPDIR": str(root), "XDG_RUNTIME_DIR": str(root),
        "XDG_CONFIG_HOME": str(root / "conf"), "XDG_STATE_HOME": str(root / "state"),
        "XDG_CACHE_HOME": str(root / "cache"), "YAZI_CONFIG_HOME": str(root / "config"),
        "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "TERM": "xterm-256color", "LANG": "en_US.UTF-8",
    }
    socket = root / f"yazi+{os.getuid()}" / ".dds.sock"
    for binary in (YAZI, YA):
        version = subprocess.check_output([binary, "--version"], env=env, cwd=start, timeout=3)
        check(b"26.8.15 " in version, "Recheck socket isolation and chooser behavior for this version")

    def launch(client):
        master, slave = pty.openpty()
        stack.callback(os.close, master)
        try:
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 100, 0, 0))
            proc = subprocess.Popen([YAZI, "--client-id", client, "--chooser-file",
                                     root / f"{client}.choice", "--cwd-file", root / f"{client}.cwd"],
                                    stdin=slave, stdout=slave, stderr=slave, cwd=start, env=env)
        finally:
            os.close(slave)
        stack.callback(stop, proc)
        threading.Thread(target=drain, args=(master,), daemon=True).start()
        return proc

    def emit(client, *command, expect=True):
        check(socket.is_socket() and client in ("881", "882"), "Lost private bus")
        result = subprocess.run([YA, "emit-to", client, *command], env=env, cwd=start,
                                capture_output=True, timeout=3)
        if expect:
            check(result.returncode == 0, "DDS did not accept action")
        else:
            if result.returncode == 0:
                return True
            check(b"not found" in result.stderr, "Unexpected DDS failure")
            return False

    a = launch("881")
    for _ in range(100):
        if socket.is_socket():
            break
        time.sleep(0.05)
    check(socket.is_socket(), "No isolated socket, cannot send")
    sub = subprocess.Popen([YA, "sub", "cd,hover,load,tab"], stdout=subprocess.PIPE,
                           env=env, cwd=start)
    stack.callback(stop, sub)
    events = queue.Queue()

    def listen():
        for line in sub.stdout:
            kind, _, sender, body = line.decode().split(",", 3)
            events.put((kind, sender, json.loads(body)))

    threading.Thread(target=listen, daemon=True).start()
    b = launch("882")
    time.sleep(1.4)
    check(sub.poll() is None and a.poll() is None and b.poll() is None, "Fixture startup failed")
    if "--tabs" in sys.argv or "--exec-tabs" in sys.argv:
        def send(*args):
            if "--exec-tabs" not in sys.argv:
                emit("882", *args)
                return True
            check(socket.is_socket(), "Lost private bus")
            result = subprocess.run([YA, "exec", *args], cwd=start,
                                    env=dict(env, YAZI_PID="882"), capture_output=True, timeout=3)
            if result.returncode:
                check(b"87654321" in result.stderr and b"not found" in result.stderr,
                      "Unexpected exec failure")
            return result.returncode == 0
        tab_trial(events, send, emit, b, root, start, dest, other, chosen)
        return
    latest = {}
    tabs = {}

    def observe(pending, seconds):
        stop_on_match = bool(pending)
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            try:
                kind, sender, data = events.get(timeout=max(0, deadline - time.monotonic()))
            except queue.Empty:
                break
            if kind == "load" and data.get("stage") != "Loaded":
                continue
            if kind == "tab":
                continue
            if sender in ("881", "882"):
                check(tabs.setdefault(sender, data["tab"]) == data["tab"], "Unexpected tab change")
            latest[sender, kind] = data.get("url")
            pending.discard((sender, kind, data.get("url")))
            if stop_on_match and not pending:
                break
        check(not pending, "Expected completion evidence missing")
        return latest

    emit("881", "cd", dest)
    load_first = "--wait-load" in sys.argv or "--missing" in sys.argv
    if load_first:
        emit("882", "cd", other)
    else:
        if "--default" in sys.argv:
            emit("882", "reveal", chosen)
        else:
            emit("882", "reveal", chosen, "--no-dummy")
    observe({("881", "cd", str(dest)), ("882", "cd", str(other)),
             ("882", "load", str(other)), ("881", "load", str(dest))}, 5)
    # The exit code above alone did not establish hover on a cold directory.
    if "--missing" in sys.argv:
        absent = other / "not present.txt"
        check(not absent.exists(), "Synthetic name unexpectedly exists")
        emit("882", "reveal", absent)
        hover = observe(set(), 0.8).get(("882", "hover"))
        emit("882", "open")
        check(b.wait(4) == 0, "Chooser did not exit")
        result = root / "882.choice"
        found = result.read_bytes().rstrip(b"\n") if result.is_file() else b""
        print("Missing file, last hover on absent:", hover == str(absent),
              "chooser returned absent:", found == os.fsencode(absent),
              "file exists:", absent.exists())
        return
    if not load_first:
        hover = observe(set(), 0.5).get(("882", "hover"))
        print("Cold last observed hover matches target:", hover == str(chosen))
    if "--cold" in sys.argv or "--default" in sys.argv:
        # Only synthetic files in a --chooser-file instance. Measure actual result.
        emit("882", "open")
        check(b.wait(4) == 0, "Cold chooser did not exit")
        found = (root / "882.choice").read_bytes().rstrip(b"\n")
        print("Cold chooser returned target:", found == os.fsencode(chosen))
        print("Cold chooser returned first row:", found == os.fsencode(other / "1.txt"))
        return
    emit("882", "reveal", chosen, "--no-dummy")
    observe({("882", "hover", str(chosen))}, 3)
    # Noninteractive open with --chooser-file returns the selected path and exits.
    emit("882", "open")
    check(b.wait(4) == 0, "Chooser did not exit cleanly")
    check((root / "882.choice").read_bytes().rstrip(b"\n") == os.fsencode(chosen),
          "Wrong chooser result")
    time.sleep(0.25)
    early = emit("882", "cd", start, expect=False)
    print("Exit 0 for recently exited peer at 250 ms:", early)
    if early:
        time.sleep(5.5)
        check(not emit("882", "cd", start, expect=False), "Obsolete peer still advertised")
    emit("881", "quit")
    check(a.wait(4) == 0, "Remaining instance did not quit")
    check((root / "881.cwd").read_bytes().rstrip(b"\n") == os.fsencode(dest), "Wrong peer moved")
    print("PASS two private sessions, addressed cd/reveal, load and hover, chooser, stale ID, cwd")


def tab_trial(events, send, emit, peer, root, start, dest, other, chosen):
    # Observe a separate window of events per action. An absence here only bounds
    # the observation interval. Never send a malformed tab selector to a live bus.
    def collect(seconds):
        until = time.monotonic() + seconds
        items = []
        while time.monotonic() < until:
            try:
                kind, sender, data = events.get(timeout=max(0, until - time.monotonic()))
            except queue.Empty:
                break
            if sender == "882" and (kind != "load" or data.get("stage") == "Loaded"):
                items.append((kind, data.get("tab", data.get("id")), data.get("url")))
        return items

    def for_url(events, event, path):
        return {tab for kind, tab, url in events if kind == event and url == str(path)}

    def step(*args):
        check(send(*args), "Action returned an error")
        return collect(0.8)

    second = dest / "two.txt"
    second.write_text("synthetic")
    collect(0.1)
    init = step("cd", dest)
    original, = for_url(init, "cd", dest)
    check(original in for_url(init, "load", dest), "Missing original tab load")
    created = step("tab_create", start)
    active, = for_url(created, "cd", start)
    check(active != original and ("tab", active, None) in created, "Missing new active tab")
    selector = f"--tab={original}"
    warm = step("reveal", second, "--no-dummy", selector)
    cold = step("cd", other, selector)
    reveal = step("reveal", chosen, "--no-dummy", selector)
    accepted = send("cd", dest, "--tab=87654321")
    stale = collect(0.8)
    malformed = step("cd", dest, "--tab=absent")
    emit("882", "quit")
    check(peer.wait(4) == 0, "Quit failed")
    observed = {
        "warmTargetHover": original in for_url(warm, "hover", second),
        "coldTargetCD": original in for_url(cold, "cd", other),
        "coldTargetLoad": original in for_url(cold + reveal, "load", other),
        "coldActiveLoad": active in for_url(cold + reveal, "load", other),
        "coldTargetHover": original in for_url(reveal, "hover", chosen),
        "changedActiveTab": any(event[0] == "tab" for event in warm + cold + reveal),
        "unknownNumberAccepted": accepted,
        "unknownNumberCD": bool(for_url(stale, "cd", dest)),
        "invalidTextActiveCD": active in for_url(malformed, "cd", dest),
        "exitCwdAtDestination": (root / "882.cwd").read_bytes().rstrip(b"\n") == os.fsencode(dest),
    }
    print(json.dumps(observed, sort_keys=True))


if __name__ == "__main__":
    check(len(sys.argv) == 1 or (len(sys.argv) == 2 and sys.argv[1] in
          {"--default", "--cold", "--wait-load", "--tabs", "--exec-tabs", "--missing"}), "Choose one documented trial")
    with tempfile.TemporaryDirectory(dir="/private/tmp", prefix="hy-") as tmp, ExitStack() as cleanup:
        run(Path(tmp), cleanup)
