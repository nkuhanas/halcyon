"""Read archived timings by default. --sample compares disposable private PTYs only.

Requires the signed personal installation, the owner's metadata row and an
already generated Storm theme. No theme switch, remote session or live tab.
"""
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import pty
import re
import select
import struct
import subprocess as sub
import sys
import tempfile
import termios
import time

from files_pty import YAZI, require

ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "docs/performance/files/terminal.json"
HOST = Path.home() / "Applications/Halcyon Files.app/Contents/MacOS/halcyon-files"
RUNS = 24
FIELDS = ("ready_us", "cpu_us", "physical_kib", "resident_kib")


def trial(folder, route):
    from bench import meter

    # Same terminal protocol, real read-only config, empty state/cache, no
    # registration on the normal DDS bus. The reader never persists PTY data.
    with tempfile.TemporaryDirectory(dir=folder, prefix="isolated.") as tmp:
        env = {k: os.environ[k] for k in ("TMPDIR", "HOME", "USER", "LOGNAME") if k in os.environ}
        env.update(PATH="/opt/homebrew/bin:/usr/bin:/bin", LANG="en_US.UTF-8", TERM="xterm-256color",
                   COLORTERM="truecolor", XDG_RUNTIME_DIR=tmp, XDG_CACHE_HOME=tmp, XDG_STATE_HOME=tmp)
        command = [HOST, "terminal"] if route == "storm" else [YAZI]
        master, slave = pty.openpty()
        proc = None
        try:
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 122, 0, 0))
            start = time.monotonic_ns()
            proc = sub.Popen([*command, folder / "In tray"], stdin=slave, stdout=slave, stderr=slave,
                             env=env, cwd=folder)
            os.close(slave)
            slave = -1
            frame = bytearray()
            while b"Modified" not in frame or b"sample.txt" not in frame:
                require(time.monotonic_ns() - start < 3_000_000_000 and len(frame) < 262144 and
                        proc.poll() is None, "PTY did not show the expected fixture")
                if not select.select([master], [], [], 0.1)[0]:
                    continue
                block = os.read(master, 32768)
                require(block, "PTY disconnected")
                frame.extend(block)
                if b"\x1b[6n" in block:
                    os.write(master, b"\x1b[1;1R")
                if b"\x1b[c" in block or b"\x1b[0c" in block:
                    os.write(master, b"\x1b[?62;4;22c")
            ready = (time.monotonic_ns() - start) // 1000
            expected = b"137;221;255" if route == "storm" else b"137;180;250"
            require(expected in frame.split(b"Modified")[0][-95:], "unexpected palette for metadata")
            first = meter.usage(proc.pid)
            time.sleep(.10)
            last = meter.usage(proc.pid)
            require(proc.poll() is None and first["proc_start_abstime"] == last["proc_start_abstime"],
                    "wrong session lifetime")
            return [ready, round((last["user_time"] + last["system_time"]) * meter.NS / 1000),
                    last["phys_footprint"] // 1024, last["resident_size"] // 1024]
        finally:
            if slave >= 0:
                os.close(slave)
            if proc and proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(1)
                except sub.TimeoutExpired:
                    proc.kill()
                    proc.wait()
            os.close(master)


def sample():
    sub.run(["codesign", "--verify", "--strict", HOST.parents[2]], check=True, capture_output=True)
    status = json.loads(sub.check_output([HOST, "status", "--json"], timeout=5))
    require(status["tools"] and status["theme"] == "poimandres-storm", "requires an active Storm profile")
    revision = sub.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    sub.run(["git", "diff", "--quiet", "HEAD", "--", "apps", "packages", "Package.swift"], cwd=ROOT, check=True)
    rows = []
    with tempfile.TemporaryDirectory(prefix="hf.cost.", dir="/private/tmp") as name:
        folder = Path(name)
        tray = folder / "In tray"
        tray.mkdir()
        for item in ("1.txt", "2 sample.txt"):
            (tray / item).write_text("fixture\n")
        for i in range(-2, RUNS):
            order = ["storm", "direct"] if i % 2 else ["direct", "storm"]
            record = {key: trial(folder, key) for key in order}
            if i >= 0:
                rows.append(record)
    return dict(schema=1, source=revision, fields=list(FIELDS), warmup_pairs=2, pairs=rows)


def report(data):
    require(set(data) == {"schema", "source", "fields", "warmup_pairs", "pairs"} and data["schema"] == 1 and
            re.fullmatch("[0-9a-f]{40}", data["source"]) and data["fields"] == list(FIELDS) and
            data["warmup_pairs"] == 2 and len(data["pairs"]) == RUNS, "archive header")
    print(f"{RUNS} pairs · nearest rank p50 / p95 / max")
    for i, row in enumerate(data["pairs"]):
        require(list(row) == (["storm", "direct"] if i % 2 else ["direct", "storm"]), "pair order")
        for values in row.values():
            require(len(values) == len(FIELDS) and all(type(x) is int and x > 0 for x in values), "missing metric")
    for i, key in enumerate(FIELDS):
        for cohort in ("direct", "storm", "paired difference"):
            values = sorted((r[cohort][i] if cohort in r else r["storm"][i] - r["direct"][i]) for r in data["pairs"])
            print(key, cohort, *(values[math.ceil(len(values) * p) - 1] for p in (.5, .95, 1)))
    print("PASS · shape and accounting only. These are observed costs, not a target gate.")


if __name__ == "__main__":
    if sys.argv[1:] == ["--sample"]:
        print(json.dumps(sample(), indent=2))
    elif len(sys.argv) == 1:
        raw = ARCHIVE.read_bytes()
        manifest = ARCHIVE.with_name("SHA256SUMS").read_text()
        require(manifest == hashlib.sha256(raw).hexdigest() + "  terminal.json\n", "archive digest")
        report(json.loads(raw))
    else:
        raise SystemExit("Usage: files_cost.py [--sample]")
