"""Exercise native floating order or compare the normalized workspace path with simulated effects.

This never starts a window manager. For --compare, read two exact historical files, stage
their private working directory, and install a recording no-op *there only*.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import resource
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
PIN = {
    "focus-workspace.sh": "dc16813a02b36355e4125d4e715ba5abaa30641f12a3537e19bc2467db7636dc",
    "workspace-intent.sh": "bcc3074185e8c2a2bcb9f69bf1751e7b3601f178eb5e7117edb7f06a292fd5f0",
}
SEQUENCE = [*range(2, 11), 1, *range(12, 21), 11]
RECEIVER = """#!/bin/bash
set -eu
[[ $# == 2 && "$1" == eval && "$2" == "workspace $TARGET && move-mouse monitor-force-center" ]]
printf '%s\\n' "$TARGET" >> "$HOME/received"
"""


def ranks(values):
    ordered = sorted(values)
    return {key: ordered[math.ceil(q * len(values)) - 1]
            for key, q in [("p50", .50), ("p95", .95), ("p99", .99), ("max", 1.)]}


def cpu():
    item = resource.getrusage(resource.RUSAGE_CHILDREN)
    return item.ru_utime + item.ru_stime


def incumbent(source, iterations):
    with tempfile.TemporaryDirectory(prefix="wm-baseline-") as work:
        temp = Path(work)
        for name, expected in PIN.items():
            data = (source / name).read_bytes()
            if hashlib.sha256(data).hexdigest() != expected:
                raise SystemExit(f"Refusing unreviewed helper {name}")
            (temp / name).write_bytes(data)
        fake = temp / "aerospace-client.sh"
        fake.write_text(RECEIVER)
        fake.chmod(0o700)
        state = temp / "intent"
        state.mkdir(mode=0o700)

        def execute(n):
            command = ["/bin/bash", str(temp / "focus-workspace.sh"), str(n)]
            env = {"HOME": work, "PATH": "/usr/bin:/bin", "TMPDIR": work, "TARGET": str(n),
                   "AEROSPACE_WORKSPACE_INTENT_ROOT": str(state)}
            start = time.monotonic_ns()
            subprocess.run(command, env=env, cwd=work, timeout=2, check=True, stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            duration = time.monotonic_ns() - start
            token, phase, target = (state / "current.tsv").read_text().strip().split("\t")
            assert token and phase == "settled" and int(target) == n
            return duration

        for n in SEQUENCE:
            execute(n)
        start = cpu()
        latencies = [execute(n) for n in SEQUENCE * iterations]
        total = cpu() - start
        received = [int(x) for x in (temp / "received").read_text().splitlines()]
        assert received == SEQUENCE * (1 + iterations)
        return {"requests": len(latencies), "completed": len(latencies), "warmup": len(SEQUENCE),
                "iterations": iterations, "transactionNS": ranks(latencies), "childrenCPUNS": round(1e9 * total),
                "helperHashes": PIN}


def native(windows, iterations):
    raw = json.loads(subprocess.check_output(
        [ROOT / ".build/release/halcyon-wm-check", "benchmark", str(windows), str(iterations)],
        stdin=subprocess.DEVNULL, timeout=20))
    assert raw["requests"] == len(SEQUENCE) * iterations == raw["admitted"] == raw["completed"]
    assert raw["frameChanges"] == 2 * windows * iterations and raw["windows"] == windows
    for key in ("transactionNS", "planningNS"):
        assert len(raw[key]) == raw["completed"]
        raw[key] = ranks(raw[key])
    return raw


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--compare", type=Path, help="Path to the pinned macos/scripts directory")
    mode.add_argument("--floating", action="store_true", help="Check order decisions with synthetic readback")
    args = parser.parse_args()
    if args.floating:
        rows = json.loads(subprocess.check_output(
            [ROOT / ".build/release/halcyon-wm-check", "benchmark-floats"], stdin=subprocess.DEVNULL, timeout=20))
        for row in rows:
            for key in ("orderedNS", "repairNS"):
                assert len(row[key]) == row["pairs"]
                row[key] = ranks(row[key])
        print(json.dumps(rows, indent=2, sort_keys=True))
        raise SystemExit
    record = {"native": [native(n, i) for n, i in [(30, 10), (30, 250), (96, 250)]]}
    if args.compare:
        record["legacy"] = incumbent(args.compare, 10)
    print(json.dumps(record, indent=2, sort_keys=True))
