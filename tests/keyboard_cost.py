"""Offline evidence checks for keyboard migration. No live hardware, profiles or event streams."""
import hashlib
import json
import math
from pathlib import Path
import re
from statistics import mean
import sys

from bar_performance import check, number, require, MEMORY, MIB, PEAK, RATES
from input_cost import reconcile

ROOT = Path(__file__).resolve().parents[1] / "docs/performance/keyboard"
PHASES = ("before", "switch", "removed", "updated")
POLICY = ("fixture", "full-map")


def archive():
    names = sorted(["sources.json", "admission.jsonl"] + [f"{p}.jsonl" for p in POLICY] +
                   [f"{p}-{group}.jsonl" for p in PHASES for group in ("desktop", "services")])
    sums = [hashlib.sha256((ROOT / k).read_bytes()).hexdigest() + "  " + k for k in names]
    require(sums == (ROOT / "SHA256SUMS").read_text().splitlines(), "keyboard evidence changed")
    source = json.loads((ROOT / "sources.json").read_text())
    require(source["samples"] == 241 and source["stepMS"] == 250, "cadence")
    require(set(source["runs"]) == set(PHASES), "incomplete runs")
    for phase, spec in source["runs"].items():
        require(all(re.fullmatch("[0-9a-f]{40}", spec[key]) for key in ("collector", "input", "wm")),
                "source revision")
        require(spec["option"] == ("--karabiner" if phase == "before" else "--keyboard"), "wrong invocation")
    require(source["runs"]["updated"]["input"] == source["benchmarkSource"], "wrong policy build")


def rows(name, expected):
    data = [json.loads(line) for line in (ROOT / f"{name}.jsonl").read_text().splitlines()]
    require(len(data) == expected, "missing trial")
    return data


def admission():
    # The second snapshot extends the first. Neither is a second test run.
    last_count = last_max = 0
    counters = ("admitted", "pending", "refused", "uncertain", "interrupted", "utilityFailures")
    for record in rows("admission", 2):
        require(set(record) == {"admission", *counters} and
                all(type(record[k]) is int and record[k] >= 0 for k in counters), "admission fields")
        timing = record["admission"]
        require(set(timing) == {"count", "p50US", "p95US", "maxUS"} and
                all(type(value) is int for value in timing.values()), "bounded timings")
        require(20 <= timing["count"] == record["admitted"] < 100 and
                timing["count"] > last_count, "wrong sample size")
        require(0 <= timing["p50US"] <= timing["p95US"] <= timing["maxUS"] and
                timing["maxUS"] >= last_max, "timing order")
        require(not any(record[k] for k in counters[1:]), "unsettled or failed delivery")
        last_count, last_max = timing["count"], timing["maxUS"]
        print("updated · cumulative WM admissions and round trip µs p50/p95/max",
              last_count, timing["p50US"], timing["p95US"], last_max)


def services(phase):
    items = rows(phase + "-services", 2)
    expected = 3 if phase in ("before", "switch") else 0
    for entry in items:
        require(set(entry) == {"processes", "residentBytesAtStart", "residentBytesAtEnd",
                               "elapsedSeconds", "cpuPercentOfOneCore"}, "unexpected service fields")
        require(all(number(v) for v in entry.values()) and 60 <= entry["elapsedSeconds"] < 90, "service interval")
        require(entry["processes"] == expected, "protected process count")
        for key in ("residentBytesAtStart", "residentBytesAtEnd"):
            require((entry[key] > 0) == bool(expected), "service RSS mismatch")
        require(expected or not entry["cpuPercentOfOneCore"], "absent service CPU")
    require(items[0]["residentBytesAtEnd"] == items[1]["residentBytesAtStart"], "unmatched service boundary")
    print(phase, "protected count, CPU %, RSS MiB at three endpoints", expected,
          round(mean(x["cpuPercentOfOneCore"] for x in items), 4),
          *(round(n / MIB, 3) for n in (items[0]["residentBytesAtStart"], *(x["residentBytesAtEnd"] for x in items))))


def desktop(phase):
    items = rows(phase + "-desktop", 2)
    before = phase == "before"
    inputs = ["pointer", "keyboardUser"] if before else ["input"]
    for row in items:
        parts = row["components"]
        require(set(row) == {"native", "combined", "components"} | ({"predecessor"} if before else set()),
                "cohort mismatch")
        require(set(parts) == {"wm", "bar", *inputs} | (set() if before else {"mappingGuard"}), "component mismatch")
        for group in [row["combined"], row["native"], *parts.values()]:
            check(group)
        reconcile(row["combined"], [parts[name] for name in ("wm", "bar", *inputs)])
        if before:
            require(row["predecessor"] == parts["keyboardUser"], "vendor boundary")
            reconcile(row["native"], [parts[k] for k in ("wm", "bar", "pointer")])
        else:
            require(row["native"] == row["combined"], "unexpected predecessor")
            # The guardian is measured separately AND counted once within Input.
            require(parts["input"]["elapsedSeconds"] == parts["mappingGuard"]["elapsedSeconds"], "guard interval")
            require(all(parts["mappingGuard"][k][q] <= parts["input"][k][q] for k in MEMORY for q in PEAK)
                    and all(parts["mappingGuard"][r] <= parts["input"][r] for r in RATES), "guard accounting")
    first = {}
    for component in [*items[0]["components"], "combined"]:
        group = [r["combined"] if component == "combined" else r["components"][component] for r in items]
        stats = [mean(x[key]["p50"] for x in group) / MIB for key in MEMORY]
        rates = [mean(x[k] for x in group) for k in RATES]
        require(all(math.isfinite(v) for v in stats + rates), "bad values")
        print(phase, component, *(f"{v:.4f}" for v in stats + rates))
        first[component] = stats[0]
    # Compare sums of component medians. The directly sampled whole desktop
    # is always reported separately. Component quantiles need not be additive.
    return sum(first[name] for name in inputs)


def policy(name):
    times = ("p50BatchNS", "p95BatchNS", "p99BatchNS", "maxBatchNS")
    for row in rows(name, 3):
        require(set(row) == {"batchEvents", "warmupBatches", "samples", "elapsedNS", *times}
                and all(type(x) is int and x > 0 for x in row.values()), "policy fields")
        require((row["batchEvents"], row["warmupBatches"], row["samples"]) == (70, 500, 10_000), "workload")
        stats = [row[k] for k in times]
        require(stats == sorted(stats) and stats[-1] <= row["elapsedNS"] <= stats[-1] * row["samples"], "timings")
        print(name, "ns per batch p50/p95/p99/max", *stats)


if __name__ == "__main__":
    if len(sys.argv) != 1:
        sys.exit("Run python3 -B tests/keyboard_cost.py")
    archive()
    print("group · mean p50 physical/RSS MiB · direct/child CPU % · interrupt/package wakes per second")
    result = {}
    for name in PHASES:
        result[name] = desktop(name)
        services(name)
    old, new = result["before"], result["updated"]
    print(f"Login input components {old:.2f} → {new:.2f} MiB · {old-new:.2f} MiB reduction ({100*(1-new/old):.1f}%)")
    admission()
    for label in POLICY:
        policy(label)
    print("PASS · accounting and archive integrity. No energy, user-perceived latency or numerical gate verdict.")
