"""Read only aggregate data. No app, device or live preference access."""
import hashlib
import json
import math
from pathlib import Path
import re
from statistics import mean
import sys

from bar_performance import check, require, MEMORY, MIB, PEAK, RATES

ARCHIVE = Path(__file__).resolve().parents[1] / "docs/performance/input"
GROUPS = ("linearmouse", "trackpad", "receiver")


def validate_archive():
    names = [f"{name}.jsonl" for name in (*GROUPS, "wheel")] + ["sources.json"]
    expected = [hashlib.sha256((ARCHIVE / name).read_bytes()).hexdigest() + "  " + name for name in names]
    require(expected == (ARCHIVE / "SHA256SUMS").read_text().splitlines(), "input evidence changed")
    source = json.loads((ARCHIVE / "sources.json").read_text())
    require(re.fullmatch("[a-f0-9]{40}", source["collector"])
            and source["receiver"]["source"] == source["wheel"]["source"] == source["collector"]
            and source["samplesPerWindow"] == 241 and source["stepMilliseconds"] == 250, "source or cadence")
    for name in GROUPS:
        flag = "--linearmouse" if name == "linearmouse" else "--input"
        require(source[name]["command"] == f"tools/profile-desktop.sh --live {flag}", "cohort")


def rows(name, count):
    data = [json.loads(line) for line in (ARCHIVE / f"{name}.jsonl").read_text().splitlines()]
    require(len(data) == count, "incomplete archive")
    return data


def reconcile(total, parts):
    for part in parts:
        require(part["elapsedSeconds"] == total["elapsedSeconds"], "different intervals")
    for rate in RATES:
        require(math.isclose(total[rate], sum(part[rate] for part in parts), abs_tol=1e-9), "unaccounted rate")
    # Pointwise sums dominate each part. Quantiles do not in general add.
    for key in MEMORY:
        for q in PEAK:
            require(max(part[key][q] for part in parts) <= total[key][q]
                    <= sum(part[key]["max"] for part in parts), "unaccounted bytes")


def desktop(name):
    before = name == "linearmouse"
    intervals = rows(name, 2)
    for window in intervals:
        require(set(window) == {"components", "native", "combined"} | ({"predecessor"} if before else set()),
                "unexpected processes")
        parts = window["components"]
        require(set(parts) == {"pointer", "bar", "wm"}, "component coverage")
        for item in [*parts.values(), window["combined"], window["native"]]:
            check(item)
        reconcile(window["combined"], parts.values())
        if before:
            require(parts["pointer"] == window["predecessor"], "wrong predecessor")
            reconcile(window["native"], [parts["bar"], parts["wm"]])
        else:
            require(window["combined"] == window["native"], "duplicate writer")
    for component in ("pointer", "wm", "bar", "combined"):
        group = [w["combined"] if component == "combined" else w["components"][component] for w in intervals]
        stats = [mean(r[k]["p50"] for r in group) / MIB for k in MEMORY]
        rates = [mean(r[k] for r in group) for k in RATES]
        print(name, component, *(f"{v:.4f}" for v in stats + rates))
    return mean(w["components"]["pointer"][MEMORY[0]]["p50"] for w in intervals) / MIB


def wheel():
    times = ("p50BatchNS", "p95BatchNS", "p99BatchNS", "maxBatchNS")
    for row in rows("wheel", 3):
        require(row.keys() == {"total", "batch", "reversed", *times}
                and all(type(x) is int and x > 0 for x in row.values()), "wheel fields")
        require((row["total"], row["batch"], row["reversed"]) == (50000, 100, 40000), "wheel workload")
        values = [row[k] for k in times]
        require(values == sorted(values), "wheel quantiles")
        print("batch ns p50/p95/p99/max", *values)


if __name__ == "__main__":
    if len(sys.argv) != 1:
        sys.exit("Run python3 -B tests/input_cost.py")
    validate_archive()
    print("process · mean p50 physical/RSS MiB · direct/child CPU % · interrupt/package wakes per second")
    old, pad, usb = (desktop(group) for group in GROUPS)
    print(f"Trackpad-only difference {old-pad:.2f} MiB ({100*(old-pad)/old:.1f}%). Active receiver {usb:.2f} MiB.")
    wheel()
    print("PASS · evidence integrity and workload accounting. No end-to-end latency or energy claim.")
