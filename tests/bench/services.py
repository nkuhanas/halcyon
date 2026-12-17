"""Explicit read-only check of the two installed clients. Do not archive their output."""
import json
import math
import os
from pathlib import Path
import socket
import stat
import subprocess
import sys
import time


def require(condition, reason):
    if not condition:
        sys.exit(reason)


def denied(name):
    folder = Path(subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip())
    endpoint = folder / name
    info = endpoint.lstat()
    require(stat.S_ISSOCK(info.st_mode) and info.st_uid == os.getuid()
            and stat.S_IMODE(info.st_mode) == 0o600, "Unexpected owner or mode")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as peer:
        peer.settimeout(2)
        peer.connect(str(endpoint))
        try:
            require(peer.recv(1) == b"", "Unenrolled process received a challenge")
        except ConnectionResetError:
            pass


def sample(kind):
    binary = Path.home() / "Applications" / f"Halcyon {kind}.app/Contents/MacOS/halcyon-{kind.lower()}"
    command = [binary, "--suite-status" if kind == "Input" else "--check-services"]
    before = time.perf_counter_ns()
    result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, timeout=6)
    elapsed = time.perf_counter_ns() - before
    require(result.returncode == 0, "Installed status unavailable")
    if kind == "Input":
        summary = json.loads(result.stdout)
        require(summary["system"]["apps"] == [] and summary["clipboard"]["recent"] == [], "Non-aggregate status")
        require(summary["power"]["state"] in {"normal", "held", "unmanaged"}, "Power unconfirmed")
    else:
        require(result.stdout.startswith("Settings · power ".encode()), "No Settings reply")
    return elapsed


if __name__ == "__main__":
    if sys.argv[1:] != ["--live-status"]:
        sys.exit(64)
    try:
        for name in ("halcyon-power-v1", "halcyon-copy-v1"):
            denied(name)
        trials = {"Input": [], "Settings": []}
        for i in range(44):
            for kind in (list(trials) if i % 2 else reversed(trials)):
                elapsed = sample(kind)
                if i >= 4:
                    trials[kind].append(elapsed)
        for kind, items in trials.items():
            items.sort()
            row = {"operation": "signed-" + kind.lower(), "unit": "ns", "warmup": 4, "n": len(items)}
            for field, percent in [("median", 50), ("p95", 95), ("max", 100)]:
                row[field] = items[math.ceil(percent * len(items) / 100) - 1]
            print(json.dumps(row, sort_keys=True))
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        sys.exit("Incomplete signed status check")
