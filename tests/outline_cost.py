"""Validate archived aggregate evidence only. No display or desktop access."""
import hashlib
import json
import math
from pathlib import Path
import sys


ARCHIVE = Path(__file__).resolve().parents[1] / "docs/performance/outline"
CONTROL = ARCHIVE.parent / "ui-capture/desktop.jsonl"
FILES = {"draw.json", "order.txt", "order-press.txt", "desktop.jsonl", "active.jsonl", "press.jsonl"}
QUANTILES = ("p50", "p95", "p99", "max")
RATES = ("cpuPercentOfOneCore", "reapedChildCPUPercentOfOneCore",
         "interruptWakeupsPerSecond", "packageIdleWakeupsPerSecond")


def check_drawing():
    data = json.loads((ARCHIVE / "draw.json").read_bytes())
    assert set(data) == {"750x948@2", "1512x948@2", "3840x2160@2"}
    for key, rows in data.items():
        assert len(rows) == 100
        assert all(len(row) == 5 and all(type(n) is int and n > 0 for n in row) for row in rows)
        wall, cpu, buffers, phys, rss = zip(*rows)
        w, h = map(int, key.split("@")[0].split("x"))
        # 4 bytes per pixel and 2x in both dimensions. Each bitmap
        # includes any row padding AppKit decided to use.
        assert len(set(buffers)) == 1
        minimum = (24 * w + 4 * (h - 24)) * 16
        assert minimum <= buffers[0] < w * h * 16
        print(key, "p50/p95/p99/max ms",
              *(round(sorted(wall)[i] / 1e6, 6) for i in (49, 94, 98, 99)),
              "p95 CPU ms", sorted(cpu)[94] / 1e6, "bitmap bytes", buffers[0],
              "peak physical/RSS MiB", round(max(phys) / 2**20, 3), round(max(rss) / 2**20, 3))


def check_pair(path):
    rows = [json.loads(line) for line in path.read_text().splitlines()]
    assert len(rows) == 2
    for index, row in enumerate(rows, 1):
        assert set(row) == {"combined", "native", "components"} and row["native"] == row["combined"]
        assert set(row["components"]) == {"bar", "wm"}
        for name, stats in [("all", row["combined"]), *row["components"].items()]:
            assert set(stats) == {"combinedFootprintBytes", "combinedResidentBytes", "elapsedSeconds", "samples",
                                  "longestConsecutiveAbove64MiB", "samplesAbove64MiB", *RATES}
            assert stats["samples"] == 241 and 59 < stats["elapsedSeconds"] < 75
            assert stats["elapsedSeconds"] == row["combined"]["elapsedSeconds"]
            assert 0 <= stats["longestConsecutiveAbove64MiB"] <= stats["samplesAbove64MiB"] <= stats["samples"]
            assert all(math.isfinite(stats[k]) and stats[k] >= 0 for k in RATES)
            for group in ("combinedFootprintBytes", "combinedResidentBytes"):
                sizes = stats[group]
                assert set(sizes) == set(QUANTILES)
                assert all(type(n) is int and n > 0 for n in sizes.values())
                assert [sizes[k] for k in QUANTILES] == sorted(sizes.values())
            print(path.parent.name, path.name, index, name, "physical MiB p50/p95/p99/max",
                  *(round(stats["combinedFootprintBytes"][k] / 2**20, 3) for k in QUANTILES),
                  "CPU/reaped/interrupt/package", *(round(stats[k], 3) for k in RATES))
        for k in RATES:
            assert math.isclose(row["combined"][k], sum(s[k] for s in row["components"].values()))


def verify():
    assert hashlib.sha256(CONTROL.read_bytes()).hexdigest() == (
        "60c0cd4b2dd04da458931b65ff3c3e9667de4299d42671c20cecc2c39e6f8796")
    pending = FILES.copy()
    for line in (ARCHIVE / "SHA256SUMS").read_text().splitlines():
        expected, name = line.split()
        assert name in pending
        pending.remove(name)
        path = ARCHIVE / name
        assert not path.is_symlink() and hashlib.sha256(path.read_bytes()).hexdigest() == expected
    assert not pending
    assert (ARCHIVE / "order.txt").read_text().strip() == (
        "PASS · 10 detached WindowServer orders between two foreign test windows, 40 exact edges, "
        "no activation, all withdrawn")
    assert (ARCHIVE / "order-press.txt").read_text().strip() == (
        "PASS · 10 press restacks, repairs and overlap returns, 160 exact edges, no activation, all withdrawn")
    check_drawing()
    for path in (CONTROL, ARCHIVE / "desktop.jsonl", ARCHIVE / "active.jsonl", ARCHIVE / "press.jsonl"):
        check_pair(path)
    print("PASS · outline evidence and accounting. No presentation or resource budget inferred.")


if __name__ == "__main__":
    if not __debug__ or len(sys.argv) != 1:
        sys.exit("Run python3 -B tests/outline_cost.py with assertions enabled")
    verify()
