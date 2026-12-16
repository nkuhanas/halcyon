"""Recompute the bar ledger without touching a desktop or writing to the archive."""
import hashlib
import json
import math
from pathlib import Path
from statistics import median
import sys


ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "docs/performance/bar"
GROUPS = {"native", "predecessor", "combined"}
PEAK = ("p50", "p95", "p99", "max")
MEMORY = ("combinedFootprintBytes", "combinedResidentBytes")
RATES = ("cpuPercentOfOneCore", "reapedChildCPUPercentOfOneCore",
         "interruptWakeupsPerSecond", "packageIdleWakeupsPerSecond")
MIB = 1 << 20


def require(valid, message):
    if not valid:
        raise ValueError(message)


def number(value):
    return type(value) in (int, float) and math.isfinite(value) and value >= 0


def check(row):
    fields = {"elapsedSeconds", "samples", "samplesAbove64MiB", "longestConsecutiveAbove64MiB"}
    require(set(row) == fields | set(MEMORY) | set(RATES), "unexpected metric fields")
    require(all(number(row[k]) for k in fields | set(RATES)), "invalid rate or counter")
    require(all(type(row[k]) is int for k in fields - {"elapsedSeconds"}), "invalid count")
    require(row["samples"] == 241 and 60 <= row["elapsedSeconds"] < 90, "incomplete sampling interval")
    require(row["longestConsecutiveAbove64MiB"] <= row["samplesAbove64MiB"] <= row["samples"],
            "inconsistent threshold counts")
    for k in MEMORY:
        mem = row[k]
        require(set(mem) == set(PEAK), "distribution fields")
        values = [mem[p] for p in PEAK]
        require(all(type(x) is int and x > 0 for x in values) and sorted(values) == values, "invalid quantiles")
    require((row[MEMORY[0]]["max"] > 64*MIB) == (row["samplesAbove64MiB"] > 0), "threshold mismatch")


def cohort(path):
    rows = [json.loads(line) for line in path.read_text().splitlines()]
    require(len(rows) == 10, "expected ten complete intervals")
    for window in rows:
        require(window.keys() == rows[0].keys() and set(window) in (GROUPS, GROUPS - {"predecessor"}),
                "cohort changed")
        for row in window.values():
            check(row)
        total, native = window["combined"], window["native"]
        if "predecessor" not in window:
            require(total == native, "unexplained process cost")
            continue
        other = window["predecessor"]
        require(other["elapsedSeconds"] == total["elapsedSeconds"] == native["elapsedSeconds"], "unaligned windows")
        for k in RATES:
            require(math.isclose(total[k], native[k] + other[k], abs_tol=1e-8), "cohort rate mismatch")
        # Joint quantiles are measured from simultaneous samples. Never sum independent medians.
        for k in MEMORY:
            require(all(total[k][q] >= max(native[k][q], other[k][q]) for q in PEAK), "component exceeds total")
            require(total[k]["max"] <= native[k]["max"] + other[k]["max"], "invalid peak")
    return rows


def row_summary(label, windows, group="combined"):
    rows = [w[group] for w in windows]
    fp, rss = MEMORY
    direct, child, interrupts, idle = RATES

    def mid(get):
        return median(get(r) for r in rows)

    def peak(get):
        return max(get(r) for r in rows)

    def rates(key):
        return f"{mid(lambda r: r[key]):.3f} / {peak(lambda r: r[key]):.3f}"

    size = mid(lambda r: r[fp]["p50"])/MIB
    footprint = f"{size:.2f} / {mid(lambda r: r[fp]['p95']) / MIB:.2f} / {peak(lambda r: r[fp]['max']) / MIB:.2f}"
    def cpu(r):
        return r[direct] + r[child]
    work = mid(cpu)
    over = sum(r["samplesAbove64MiB"] for r in rows)
    run = peak(lambda r: r["longestConsecutiveAbove64MiB"])
    print(f"| {label} | {footprint} | {mid(lambda r: r[rss]['p50'])/MIB:.2f} | {over} / {run} | "
          f"{rates(direct)} | {rates(child)} | {work:.3f} / {peak(cpu):.3f} | {rates(interrupts)} | {rates(idle)} |")
    return size, work


def show_cohorts(groups):
    print("| Active set | Footprint MiB | RSS MiB | Over / run | Direct % | Reaped % | Together % | Interrupt/s | Package idle/s |")
    print("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    results = {}
    for label, windows in groups.items():
        if "predecessor" in windows[0]:
            row_summary(label + " · native pair", windows, "native")
            row_summary(label + " · hidden bar", windows, "predecessor")
        results[label] = row_summary(label, windows)
    return results


def tables(path, label):
    data = [json.loads(s) for s in path.read_text().splitlines()]
    require(len(data) == 3, "expected three table runs")
    actions = ["change", "repeat", "scroll"]
    keys = {"panels", "rows", "each", "peakBytes", "warmBytes", "endBytes", "totalCPUUS"}
    for row in data:
        fields = {f"{action}P{p}US" for action in actions for p in (50, 95, 99, 100)}
        require(set(row) == keys | fields and all(number(v) for v in row.values()), "unexpected table fields")
        require((row["panels"], row["rows"], row["each"]) == (10, 600, 120), "table workload changed")
        require(0 < row["warmBytes"] <= row["peakBytes"] and 0 < row["endBytes"] <= row["peakBytes"], "bad peak")
        for action in actions:
            timing = [row[f"{action}P{p}US"] for p in (50, 95, 99, 100)]
            require(timing == sorted(timing), "non-monotonic latencies")

    def mid(k):
        return median(s[k] for s in data)

    def high(k):
        return max(s[k] for s in data)

    parts = []
    for action in actions:
        values = [mid(f"{action}P{p}US") for p in (50, 95, 99)] + [high(f"{action}P100US")]
        parts.append(" / ".join(f"{v/1000:.2f}" for v in values))
    print(f"| {label} | {' | '.join(parts)} | {mid('totalCPUUS')/1e6:.3f} | {high('peakBytes')/MIB:.2f} | "
          f"{mid('warmBytes')/MIB:.2f} / {mid('endBytes')/MIB:.2f} |")
    return mid("changeP95US"), mid("totalCPUUS")


def compare(old, new):
    return f"{(1 - new / old)*100:.1f}%"


def archive():
    paths = [p for p in ARCHIVE.iterdir() if p.name != "SHA256SUMS" and p.name != ".DS_Store"]
    manifest = "".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n" for p in sorted(paths))
    require((ARCHIVE / "SHA256SUMS").read_text() == manifest, "bar archive hash drift")
    sources = json.loads((ARCHIVE / "sources.json").read_text())
    versions = ("dual", "solo", "ram", "storm", "warm")
    require(set(sources["revisions"]) >= set(versions) | {"ui-after", "ui-previous", "ui-storm", "sampler",
                                                         "companion"}, "unidentified release")
    for rev in sources["revisions"].values():
        require(len(rev) == 40 and set(rev) <= set("0123456789abcdef"), "missing source revision")
    groups = {k: cohort(ARCHIVE / f"{k}.jsonl") for k in versions}
    for label, windows in groups.items():
        require(("predecessor" in windows[0]) == (label == "dual"), "wrong active set")
        evidence = sources["status"][label]
        start, end = evidence["start"], evidence["end"]
        require(all(row["panels"] == row["confirmed"] == row["banks"] == row["freshCounts"] == 2
                    and not row["ownsFocus"] for row in (start, end)), "unconfirmed display sample")
        elapsed = sum(w["combined"]["elapsedSeconds"] for w in windows)
        require(abs(end["sessionSeconds"] - start["sessionSeconds"] - elapsed) < 30, "run timing mismatch")
        for key in ("commits", "draws", "policyChecks", "workspaceSamples", "memorySamples", "controlFailures"):
            require(end.get(key, 0) >= start.get(key, 0), "decreasing counter")
    require(sources["revisions"]["warm"] == sources["revisions"]["storm"] and
            sources["status"]["warm"]["start"]["sessionSeconds"] >= sources["status"]["storm"]["end"]["sessionSeconds"],
            "warm run mismatch")
    results = show_cohorts(groups)
    for name in versions[1:]:
        print(f"\nRelative to dual, {name} used {compare(results['dual'][0], results[name][0])} less physical memory"
              f" and {compare(results['dual'][1], results[name][1])} less direct plus reaped CPU.")
    print("\n| Table | Changed ms | Repeated ms | Scroll ms | CPU s | Peak MiB | Warm / end MiB |")
    print("| --- | ---: | ---: | ---: | ---: | ---: | ---: |")
    before, after, _ = [tables(ARCHIVE / f"ui-{k}.jsonl", k) for k in ("previous", "after", "storm")]
    print(f"\nTable change p95 reduction {compare(before[0], after[0])} · CPU reduction {compare(before[1], after[1])}")
    for label in ("ram", "storm"):
        sample = json.loads((ARCHIVE / f"{label}-scans.json").read_text())
        keys = {"scans", "totalCPUUS", "p50US", "p95US", "p99US", "maxUS"}
        for field in ("Rows", "Eligible", "Unavailable"):
            keys.update(("min"+field, "max"+field))
            require(sample["min"+field] <= sample["max"+field], "bad extrema")
        require(set(sample) == keys and all(number(v) for v in sample.values()), "unexpected scan fields")
        require(sample["scans"] == 100 and sample["p50US"] <= sample["p95US"] <= sample["p99US"] <= sample["maxUS"],
                "bad scan distribution")
    print("\nPASS · archive integrity and workload accounting only. Numerical results include transient excursions.")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        archive()
    elif len(sys.argv) == 2:
        show_cohorts({"current": cohort(Path(sys.argv[1]))})
    else:
        sys.exit("usage: tests/bar_performance.py [path-to-one-cohort.jsonl]")
