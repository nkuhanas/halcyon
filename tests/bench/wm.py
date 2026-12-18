"""Exercise native workspace switches and floating order with simulated effects.

This never starts a window manager.
"""
import argparse
import json
import math
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
SEQUENCE = [*range(2, 11), 1, *range(12, 21), 11]


def ranks(values):
    ordered = sorted(values)
    return {key: ordered[math.ceil(q * len(values)) - 1]
            for key, q in [("p50", .50), ("p95", .95), ("p99", .99), ("max", 1.)]}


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
    parser.add_argument("--floating", action="store_true", help="Check order decisions with synthetic readback")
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
    print(json.dumps(record, indent=2, sort_keys=True))
