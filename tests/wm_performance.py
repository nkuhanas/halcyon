"""Verify aggregate evidence. Optional measurement runs a headless Swift fixture only."""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import re
from statistics import median
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "docs/performance/wm"
FILES = {"sources", "initial", "intervals", "repeat", "trial", "workspace", "instrumented"}
STEPS = "tile split swap solo restore send reveal back reunite full unmask float retile".split()
RATES = {"cpuPercent", "reapedCPUPercent", "idleWakeupsPerSecond", "interruptsPerSecond"}
BYTES = {"physicalBytes", "residentBytes"}
ORDINARY_LIMIT_NS = 500_000


def require(value, reason):
    if not value:
        raise ValueError(reason)


def positive(n):
    return type(n) is int and n > 0


def series(group, keys):
    require(set(group) == set(keys), "unexpected distribution keys")
    samples = [group[key] for key in keys]
    require(all(positive(n) for n in samples) and sorted(samples) == samples, "invalid quantiles")
    return samples


def archive(directory):
    sums = (directory / "SHA256SUMS").read_text().splitlines()
    content = {name: (directory / f"{name}.json").read_bytes() for name in FILES}
    expected = {f"{sha256(data).hexdigest()}  {name}.json" for name, data in content.items()}
    require(len(expected) == len(sums) and set(sums) == expected, "WM archive checksum mismatch")
    rows = {name: json.loads(data) for name, data in content.items()}
    for key in ("trialAndRepeat", "isolatedComparison", "instrumentedRepeat", "dotfiles"):
        require(re.fullmatch("[a-f0-9]{40}", rows["sources"][key]), "missing source revision")
    return rows


def costs(row, name, processes, seconds=None):
    require(set(row) == RATES | BYTES | {"name", "processes", "samples", "elapsedMS"}, "cost schema")
    require(row["name"] == name and row["processes"] == processes, "unexpected task group")
    require(positive(row["elapsedMS"]) and positive(row["samples"]) and row["samples"] > 1, "empty run")
    if seconds is not None:
        require(row["samples"] == seconds * 4 + 1 and row["elapsedMS"] >= seconds * 1000, "short interval")
    for field in RATES:
        x = row[field]
        require(type(x) in (float, int) and math.isfinite(x) and x >= 0, "invalid rate")
    for field in BYTES:
        series(row[field], ("median", "p95", "max"))


def live(rows):
    trial = rows["trial"]
    require(trial["kind"] == "proof" and trial["screens"] == 2 and trial["shortcuts"] == 56, "wrong trial")
    require(all(trial[k] is True for k in ("freshTable", "sameFront", "sameHomes", "restored")), "return evidence")
    require(trial["matchedFrames"] == trial["joined"] == 12, "window coverage")
    require(0 < trial["resumeMS"] < trial["offMS"] and trial["committed"] == len(STEPS), "unmatched completion")
    steps = trial["steps"]
    require([s["name"] for s in steps] == STEPS, "operation order")
    require(all(positive(s["writes"]) and positive(s["microseconds"]) for s in steps), "bad interval")
    require(sum(s["writes"] for s in steps) == trial["changes"] == 22, "write count")
    times = [s["microseconds"] for s in steps]
    require(sum(times) <= (trial["offMS"] - trial["resumeMS"]) * 1000, "time accounting")
    groups = [("guard-and-writer", 2), ("compatibility-streams", 2), ("suspended-incumbent", 1), ("disposable-app", 1)]
    require(len(groups) == len(trial["costs"]), "task coverage")
    for row, (name, count) in zip(trial["costs"], groups):
        costs(row, name, count)
        require(row["elapsedMS"] < trial["offMS"], "task range exceeds handoff")
    for key in ("initial", "repeat"):
        costs(rows[key], "incumbent", 1, 120)
    intervals = rows["intervals"]
    require(len(intervals) == 4 and intervals[1] == {"error": "timeout", "stage": "initialMode", "deadlineMS": 1200},
            "retain the missing mode report")
    for i in (0, 2, 3):
        costs(intervals[i], "incumbent", 1, 30)
    print(f"Live archive · 13 verified layouts, median {median(times)/1000:.3f} ms, "
          f"return {trial['resumeMS']} ms, 12/12 frames. Short baselines 3/4, one startup timeout.")


def switches(record, label):
    cohorts = [(30, 10), (30, 250), (96, 250)]
    require(len(record["native"]) == len(cohorts), "missing switch loop")
    misses = []
    ranks = ("p50", "p95", "p99", "max")
    for row, (windows, iterations) in zip(record["native"], cohorts):
        require(row["windows"] == windows and row["iterations"] == iterations and row["warmup"] == 20, "workload")
        require(row["requests"] == row["admitted"] == row["completed"] == iterations * 20, "unsettled work")
        require(row["frameChanges"] == windows * 2 * iterations, "unmatched changes")
        require(all(positive(row[k]) for k in ("cpuNS", "residentBytes", "footprintBytes")), "task data")
        plan = series(row["planningNS"], ranks)
        total = series(row["transactionNS"], ranks)
        require(all(a <= b for a, b in zip(plan, total)), "invalid plan cost")
        if windows == 30 and plan[1] > ORDINARY_LIMIT_NS:
            misses.append(f"{label} n={row['completed']} plan p95 {plan[1]} ns")
        print(f"{label} · {windows} windows × {iterations*20} switches · "
              f"plan / synthetic verified p95 {plan[1]/1000:.3f} / {total[1]/1000:.3f} µs")
    if label == "comparison":
        old = record["legacy"]
        require(old["requests"] == old["completed"] == 200 and old["iterations"] == 10
                and old["warmup"] == 20 and positive(old["childrenCPUNS"]), "legacy workload")
        require(set(old["helperHashes"]) == {"focus-workspace.sh", "workspace-intent.sh"}
                and all(re.fullmatch("[a-f0-9]{64}", h) for h in old["helperHashes"].values()), "helper pins")
        series(old["transactionNS"], ranks)
    return misses


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--measure", action="store_true", help="also rerun the release synthetic switch benchmark")
    parser.add_argument("--require-targets", action="store_true", help="exit 2 on a measured ordinary plan miss")
    args = parser.parse_args()
    rows = archive(ARCHIVE)
    live(rows)
    misses = switches(rows["workspace"], "comparison") + switches(rows["instrumented"], "repeat")
    print("PASS · WM aggregate integrity. No live operations run.")
    if args.measure:
        fresh = subprocess.check_output([sys.executable, "-B", ROOT / "tests/bench/wm.py"], timeout=65)
        misses += switches(json.loads(fresh), "current")
    if misses:
        print("MEASURED TARGET MISSES · " + ", ".join(misses))
        if args.require_targets:
            return 2
    else:
        print("PASS · 500 µs p95 ordinary workspace plan only. No sustained or end-to-end claim.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
