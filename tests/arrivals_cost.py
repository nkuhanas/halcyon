"""Recompute the send, switch and discovery comparison from redacted aggregates."""
from hashlib import sha256
import json
from pathlib import Path
from statistics import mean
import sys

from bar_performance import MEMORY, MIB, RATES, check, require
from input_cost import reconcile

ARCHIVE = Path(__file__).resolve().parents[1] / "docs/performance/arrivals"


def verify_archive():
    files = ("before.jsonl", "after.jsonl", "interaction.json", "sources.json")
    expected = [sha256((ARCHIVE / f).read_bytes()).hexdigest() + "  " + f for f in files]
    require((ARCHIVE / "SHA256SUMS").read_text().splitlines() == expected, "arrival evidence changed")
    sources = json.loads((ARCHIVE / "sources.json").read_bytes())
    require(sources["command"] == "tools/profile-desktop.sh --live --input"
            and (sources["intervalsPerCohort"], sources["samplesPerInterval"], sources["periodMS"]) == (2, 241, 250),
            "collector workload")
    require(sources["intermediate"]["bar"] == sources["after"]["bar"]
            and sources["intermediate"]["discoverySamples"] == 1, "cohort mismatch")
    print("Intermediate discovery, one sample only (ms)", sources["intermediate"]["discoveryNS"] / 1e6)


def desktop(name):
    rows = [json.loads(line) for line in (ARCHIVE / f"{name}.jsonl").read_text().splitlines()]
    require(len(rows) == 2, "missing interval")
    for row in rows:
        require(set(row) == {"combined", "native", "components"} and row["combined"] == row["native"],
                "unexpected cohort")
        parts = row["components"]
        require(set(parts) == {"wm", "bar", "pointer"}, "incomplete process graph")
        for item in [*parts.values(), row["combined"]]:
            check(item)
        reconcile(row["combined"], parts.values())
    for key in ("wm", "bar", "pointer", "combined"):
        pair = [row["combined"] if key == "combined" else row["components"][key] for row in rows]
        memory = [mean(r[k]["p50"] for r in pair) / MIB for k in MEMORY]
        rates = [mean(r[k] for r in pair) for k in RATES]
        print(name, key, *(f"{value:.4f}" for value in memory + rates))


def interaction():
    receipt = json.loads((ARCHIVE / "interaction.json").read_bytes())
    times = receipt.pop("input")
    nav = receipt.pop("navigation")
    require(receipt == dict(banks=2, confirmed=2, fresh=2, rebinds=0, checkpointFailed=False,
                            held=0, unmatched=0), "unsettled receipt")
    require(nav == dict(received=20, verified=20, withheld=0, coalesced=0, deferred=0, superseded=0,
                        cursorMatched=8, cursorUnconfirmed=0, cursorWithheld=0), "selection accounting")
    for key in ("queueNS", "submittedNS", "verifiedNS"):
        group = times.pop(key)
        require(set(group) == {"median", "p95", "max"} and all(type(n) is int for n in group.values())
                and 0 < group["median"] <= group["p95"] <= group["max"], "invalid timing")
        print(key, "median/p95/max ms", *(group[q] / 1e6 for q in ("median", "p95", "max")))
        if key == "submittedNS" and group["p95"] >= 5_000_000:
            print("MISSED · 5 ms p95 submission aspiration in mixed owner traffic")
    require(times == dict(count=24, withWrites=23, omitted=0), "unaccounted operations")


if __name__ == "__main__":
    if len(sys.argv) != 1:
        sys.exit("Run python3 -B tests/arrivals_cost.py")
    verify_archive()
    print("mean p50 footprint/RSS MiB, direct/child CPU %, interrupt/package idle wakes per second")
    desktop("before")
    desktop("after")
    interaction()
    print("PASS · integrity and accounting only. No speedup or numerical qualification implied.")
