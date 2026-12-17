"""Explicitly invoked disposable Yazi check. Never part of unattended verification."""
import argparse
from contextlib import ExitStack
import fcntl
import json
import os
from pathlib import Path
import pty
import struct
import subprocess as sub
import tempfile
import termios
import threading
import time
import uuid


ROOT = Path(__file__).resolve().parents[1]
CHECK = ROOT / ".build/release/halcyon-files-check"
YAZI = "/opt/homebrew/bin/yazi"
YA = "/opt/homebrew/bin/ya"
STORM = "poimandres-storm"
COLORS = {STORM: (b"93;228;199", b"137;221;255"), "ivory": (b"25;93;79", b"17;87;119"),
          "catppuccin-mocha": (b"166;227;161", b"137;180;250")}


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def stop(proc, fd, worker):
    # Never signal by name, DDS number, PID file or process group.
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(1)
        except sub.TimeoutExpired:
            proc.kill()
            proc.wait()
    os.close(fd)
    worker.join(1)
    require(proc.poll() is not None and not worker.is_alive(), "scratch receiver cleanup")


def drain(fd, rendered):
    # Only the private PTY. Simulate terminal protocol replies, no user keys.
    try:
        while block := os.read(fd, 32768):
            rendered.extend(block)
            if len(rendered) > 262144:
                del rendered[:-131072]
            if b"\x1b[6n" in block:
                os.write(fd, b"\x1b[1;1R")
            if b"\x1b[c" in block or b"\x1b[0c" in block:
                os.write(fd, b"\x1b[?62;4;22c")
    except OSError:
        pass


def palette(root, theme):
    out = sub.run([CHECK, "palette", theme], check=True, capture_output=True, timeout=3)
    temp = root / "next.toml"
    temp.write_bytes(out.stdout)
    temp.replace(root / "theme.toml")


def run(root, stack, reveal):
    env = {key: str(root) for key in ("TMPDIR", "HOME", "XDG_RUNTIME_DIR", "XDG_CACHE_HOME",
                                      "XDG_STATE_HOME", "XDG_CONFIG_HOME", "YAZI_CONFIG_HOME")}
    env.update(PATH="/opt/homebrew/bin:/usr/bin:/bin", LANG="en_US.UTF-8", TERM="xterm-256color", COLORTERM="truecolor")
    sock = root / f"yazi+{os.getuid()}" / ".dds.sock"
    require(not sock.exists() and len(bytes(sock)) < 104, "independent DDS address")
    palette(root, STORM)
    arguments = [str(root)]
    displays = []
    for client, names in (("881", ("In tray, 凪", "Other tab")), ("882", ("Decoy", "Other receiver"))):
        dirs = [root / name for name in names]
        for directory in dirs:
            directory.mkdir()
            for file in ("1.txt", "2 · 桜 report, final.txt"):
                (directory / file).write_bytes(b"scratch\n")
        marker = str(uuid.uuid4()).upper()
        m, s = pty.openpty()
        fcntl.ioctl(s, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 100, 0, 0))
        try:
            proc = sub.Popen([YAZI, "--client-id", client, *dirs], cwd=root, stdin=s, stdout=s, stderr=s,
                             env=dict(env, HALCYON_FILES_ID=marker))
        finally:
            os.close(s)
        frame = bytearray()
        worker = threading.Thread(target=drain, args=(m, frame), daemon=True)
        worker.start()
        stack.callback(stop, proc, m, worker)
        displays.append(frame)
        arguments.extend((str(proc.pid), marker))

        def ready(tab, selected):
            end = time.monotonic() + 3
            while time.monotonic() < end:
                require(proc.poll() is None, "premature receiver exit")
                if sock.is_socket():
                    out = sub.run([YA, "exec", "lua",
                                   "local t=cx.active local c=t.current local done,err=c.stage() "
                                   "return {marker=os.getenv('HALCYON_FILES_ID'), idx=cx.tabs.idx, "
                                   "ready=done and not err and #c.files==2 and c.cursor==0, n=#t.selected}"],
                                  env=dict(env, YAZI_ID=client), cwd=root, capture_output=True, timeout=1)
                    if out.returncode == 0:
                        value = json.loads(out.stdout)
                        require(value["marker"] == marker, "receiver mismatch")
                        if value["idx"] == tab and value.get("ready") and value["n"] == selected:
                            return
                time.sleep(.03)
            raise RuntimeError("load barrier")

        def setup(*args):
            require(sock.is_socket() and proc.poll() is None, "owner lost private socket")
            sub.run([YA, "emit-to", client, *args], env=env, cwd=root, capture_output=True, timeout=1, check=True)

        ready(1, 0)
        setup("tab_switch", "1")
        ready(2, 0)
        setup("tab_switch", "0")
        ready(1, 0)
        if client == "881":
            setup("toggle", "--state=on")
            ready(1, 1)

    def check(action, theme=STORM):
        result = sub.run([CHECK, action, *arguments, theme], timeout=7, capture_output=True, text=True)
        print(result.stdout.strip(), flush=True)
        require(result.returncode == 0, "qualification stopped at " + action)

    def colors(theme):
        for frame in displays:
            require(all(code in frame for code in COLORS[theme]), "missing true-color output for " + theme)

    colors(STORM)
    for choice in ("ivory", "catppuccin-mocha", STORM):
        for frame in displays:
            frame.clear()
        palette(root, choice)
        check("scratch-theme", choice)
        colors(choice)
    check("scratch-read")
    if reveal:
        check("scratch-reveal")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--one-reveal", action="store_true", help="issue one addressed reveal after the preflight")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(dir="/private/tmp", prefix="hf.") as name, ExitStack() as cleanup:
        folder = Path(name)
        run(folder, cleanup, options.one_reveal)
    require(not folder.exists(), "scratch tree survived cleanup")
    print("Clean · both private PTYs reaped · scratch files and socket removed")
