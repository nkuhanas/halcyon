"""Recompute the service replacement comparison from sanitized aggregates. No live I/O."""
import hashlib
import json
import math
from pathlib import Path
import re
from statistics import mean

from bar_performance import check, MIB, MEMORY, RATES, require
from input_cost import reconcile


ROOT = Path(__file__).resolve().parents[1] / "docs/performance/services"
COHORT = {"before-normal": "--keyboard", "before-held-build": "--legacy-awake",
          "before-held": "--legacy-awake", "after-held": "--native-awake"}


def archive():
    names = sorted(["sources.json"] + [f"{prefix}.jsonl" for prefix in
                                       (*COHORT, "signed", "private-copy", "isolated")])
    lines = [hashlib.sha256((ROOT / name).read_bytes()).hexdigest() + "  " + name for name in names]
    require((ROOT / "SHA256SUMS").read_text().splitlines() == lines, "service archive changed")
    info = json.loads((ROOT / "sources.json").read_bytes())
    require(all(re.fullmatch("[0-9a-f]{40}", sha) for sha in info["revisions"].values()), "source")
    require(info["cohorts"] == COHORT and info["samples"] == 241 and info["stepMS"] == 250, "workload")
    require(info["oldAndNew"]["clipboardHistory"] == "off", "inconsistent privacy mode")


def read(name, count):
    rows = [json.loads(line) for line in (ROOT / f"{name}.jsonl").read_text().splitlines()]
    require(len(rows) == count, "sample count")
    return rows


def desktop(name):
    intervals = read(name, 2)
    old = COHORT[name] == "--legacy-awake"
    components = {"input", "mappingGuard", "wm", "bar"} | ({"displayGuard"} if old else set())
    for item in intervals:
        parts = item["components"]
        require(set(parts) == components, "unexpected process")
        require(set(item) == {"combined", "native", "components"} | ({"predecessor"} if old else set()), "fields")
        for metric in (item["combined"], item["native"], *parts.values()):
            check(metric)
        reconcile(item["native"], [parts[k] for k in ("input", "wm", "bar")])
        guard = parts["mappingGuard"]
        host = parts["input"]
        require(guard["elapsedSeconds"] == host["elapsedSeconds"]
                and all(guard[r] <= host[r] for r in RATES)
                and all(guard[m]["p50"] <= host[m]["p50"] for m in MEMORY), "mapping guard subset")
        if old:
            require(item["predecessor"] == parts["displayGuard"], "wrong legacy job")
            reconcile(item["combined"], [item["native"], item["predecessor"]])
        else:
            require(item["native"] == item["combined"], "unexpected overhead")
    for kind in ["combined", *sorted(components)]:
        data = [x["combined"] if kind == "combined" else x["components"][kind] for x in intervals]
        values = [mean(x[m]["p50"] for x in data) / MIB for m in MEMORY]
        values.extend(mean(x[r] for x in data) for r in RATES)
        print(name, kind, *(f"{n:.4f}" for n in values), "physical peak", round(max(
              x[MEMORY[0]]["max"] for x in data) / MIB, 3))


def timings(name, mapping, repeats, warmup):
    rows = read(name, len(mapping) * repeats)
    keys = ["median", "p95"] + (["p99"] if warmup == 24 else []) + ["max"]
    for operation, n in mapping.items():
        hits = [row for row in rows if row["operation"] == operation]
        require(len(hits) == repeats, "operation count")
        for row in hits:
            require(set(row) == {"unit", "operation", "n", "warmup", *keys} and row["unit"] == "ns"
                    and row["n"] == n and row["warmup"] == warmup, "timing metadata")
            values = [row[k] for k in keys]
            require(sorted(values) == values and all(type(t) is int and t > 0 for t in values), "distribution")
        print(operation, "µs", *(round((mean(x[k] for x in hits) if k != "max"
                                       else max(x[k] for x in hits)) / 1000, 3) for k in keys))


def publishers():
    rows = read("private-copy", 40)
    for row in rows:
        require(set(row) == {"legacy", "native"} and all(type(t) is int and 0 < t < 5e9 for t in row.values()),
                "private comparison")
    for name in ["legacy", "native", "saved"]:
        ordered = sorted((r[name] if name != "saved" else r["legacy"] - r["native"]) / 1e6 for r in rows)
        print("publisher", name, "ms", *(round(ordered[math.ceil(len(rows) * p / 100) - 1], 3)
                                          for p in [50, 95, 100]))
    print("paired wins", sum(x["native"] < x["legacy"] for x in rows))


if __name__ == "__main__":
    archive()
    for group in COHORT:
        desktop(group)
    timings("signed", {"signed-input": 40, "signed-settings": 40}, 1, 4)
    timings("isolated", {"two-assertion-policy": 5000, "tunnel-projection": 2000,
                         "history-insert-project": 1000, "eight-private-file-urls": 200,
                         "socketpair-status": 1000}, 3, 24)
    publishers()
    print("PASS · source and measurement consistency only. No live desktop or numerical gate verdict.")
