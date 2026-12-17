"""Recompute the Rooftops comparison from aggregate records. No live sampling."""
from pathlib import Path
from statistics import median
import hashlib
import json

from bar_performance import cohort, show_cohorts

ROOT = Path(__file__).resolve().parents[1] / "docs/performance/rooftops"
NAMES = ("before", "rooftops")
MIB = 1 << 20
if not __debug__:
    raise SystemExit("Run with assertions enabled")


def measurements(file):
    return [json.loads(line) for line in (ROOT / file).read_text().splitlines()]


def report():
    rows = measurements("panels.jsonl")
    initial = measurements("initial-paint.jsonl")
    assert len(initial) == 3 and all(len(run) == 100 for run in initial)
    assert all(type(v) is int and v > 0 for run in initial for v in run)
    print("Initial render trial p95 (ms)", [sorted(run)[94] / 1e6 for run in initial])
    assert [(r["trial"], r["build"]) for r in rows] == [
        (i, name) for i in (1, 2, 3) for name in (NAMES[::-1] if i == 2 else NAMES)
    ]
    for r in rows:
        assert set(r) == {"trial", "build", "card", "memory"} and len(r["card"]) == 100
        for sample in r["card"]:
            assert len(sample) == 7 and all(type(v) is int and v >= 0 for v in sample)
            elapsed, applied, _, _, footprint, resident, _ = sample
            assert 0 < applied <= elapsed and min(footprint, resident) > 0
        m = r["memory"]
        assert (m["panels"], m["rows"], m["each"]) == (10, 600, 120)
        verbs, ranks = ("scroll", "change", "repeat"), (50, 95, 99, 100)
        counters = {"panels", "rows", "each", "peakBytes", "warmBytes", "endBytes", "totalCPUUS"}
        assert set(m) == counters | {f"{verb}P{p}US" for verb in verbs for p in ranks}
        assert all(type(v) is int and v > 0 for v in m.values())
        for verb in verbs:
            values = [m[f"{verb}P{p}US"] for p in ranks]
            assert values == sorted(values)
    for name in NAMES:
        trials = [r for r in rows if r["build"] == name]
        samples = [s for r in trials for s in r["card"]]
        for field, label in [(0, "Activity elapsed"), (2, "Activity CPU")]:
            times = sorted(s[field] for s in samples)
            print(name, label, "ms p50/p95/p99/max", *(round(times[i] / 1e6, 3) for i in (149, 284, 296, 299)))
        print(name, "Activity peak MiB", round(max(s[4] for s in samples) / MIB, 2))
        for verb in ("scroll", "change", "repeat"):
            p95 = [r["memory"][verb + "P95US"] for r in trials]
            worst = max(r["memory"][verb + "P100US"] for r in trials)
            print(name, verb, "ms median p95 / max", median(p95) / 1000, worst / 1000)
        print(name, "Memory peak MiB", round(max(r["memory"]["peakBytes"] for r in trials) / MIB, 2),
              "CPU seconds per 10 opens", round(median(r["memory"]["totalCPUUS"] for r in trials) / 1e6, 3))


if __name__ == "__main__":
    files = sorted(ROOT.glob("*.jsonl"))
    assert len(files) == 4
    actual = "".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n" for p in files)
    assert actual == (ROOT / "data.sha256").read_text()
    report()
    series = {name: cohort(ROOT / (name + ".jsonl")) for name in NAMES}
    assert all(set(row) == {"native", "combined"} for group in series.values() for row in group)
    show_cohorts(series)
    print("PASS · recorded workloads and data integrity only")
