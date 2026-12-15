"""Collect aggregate offline release measurements or validate a saved cohort."""

import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BIN = ROOT / ".build/release"
COUNTERS = ("uptimeNs", "cpuNs", "interrupts", "packageWakeups", "energyNJ")
TRIALS = (1, 2, 3)
SIZES = (30, 150, 1000)
EDITS = ("resize", "focus", "move", "joinClose", "send", "topology")
LATENCIES = {
    "desktop": ("latencyNs", "threadCPUNs"),
    "delegation": ("ownerNs", "preemptNs", "cancelNs", "revokeNs", "cleanupNs", "queuedToRevokeNs",
                   "offerToIssueNs", "clockPairNs"),
    "simulator": ("commitPathNs", "fullReadbackNs", "issueAndVerifyNs", "prepareNs", "timerNs"),
}
WARMUPS = {"desktop": 64, "delegation": 100, "simulator": 50, "render": 48, "paced": 120, "peers": 10}


def jobs():
    preview = BIN / "halcyon-preview"
    for trial in TRIALS:
        for suite in ("desktop", "delegation", "simulator"):
            yield suite, trial, [BIN / f"halcyon-{suite}-check", "benchmark"]
        yield "render", trial, [preview, "--benchmark"]
    yield "allocations", 1, [ROOT / "tools/profile-offline.sh"]
    yield "settle", 1, [preview, "--idle", "60"]
    yield "retention", 1, [preview, "--retention"]
    yield "peers", 1, [BIN / "halcyon-delegation-check", "retention"]
    yield "paced", 1, [preview, "--paced", "600"]
    for trial in TRIALS:
        yield "idle", trial, [preview, "--idle", "600"]


def samples(row):
    if "before" in row:
        return [row["before"], row["after"]]
    if "warm" in row:
        return [row["warm"], *row.get("checkpoints", []), row["settled"], row["after"]]
    return []


def collect(directory, run):
    if run:
        directory.mkdir(parents=True, exist_ok=False)
        subprocess.run(["tools/build.sh", "release"], cwd=ROOT, check=True, stdout=sys.stderr)
    for suite, trial, command in jobs():
        if suite in ("desktop", "delegation", "simulator", "render"):
            file = directory / f"{suite}-{trial}.jsonl"
        elif suite == "idle":
            file = directory / f"idle-{trial}.json"
        else:
            file = directory / (suite + (".jsonl" if suite == "allocations" else ".json"))
        if run:
            print(f"{suite} trial {trial}", file=sys.stderr, flush=True)
            with file.open("x") as output:
                subprocess.run(command, cwd=ROOT, check=True, stdout=output)
        with file.open() as raw:
            for row in map(json.loads, raw):
                # Retain deltas only. Never publish host uptime or a process identifier.
                readings = samples(row)
                for sample in reversed(readings):
                    for key in COUNTERS:
                        sample[key] -= readings[0][key]
                yield dict(suite=suite, trial=trial, **row)


def require(valid, message):
    if not valid:
        raise ValueError(message)


def verify(rows):
    def group(suite, trial=1):
        return [r for r in rows if (r["suite"], r["trial"]) == (suite, trial)]

    desktop = {("clock-pair", 0), ("owner-alone", 7), ("owner-while-agent-held", 7),
               ("navigation-alone", 7), ("navigation-while-agent-held", 7), ("revoke-to-owner-view", 7)}
    desktop.update((f"planner-{shape}-{op}", n)
                   for shape in ("balanced", "skew") for op in EDITS for n in SIZES)
    desktop.update((f"bridge-balanced-{op}", n) for op in ("resize", "topology") for n in SIZES)
    render = {("full-frame", 1), ("full-frame", 2), ("two-rails", 2), ("step-and-render", 2),
              ("owner-click", 2), ("owner-click-while-agent-held", 2)}
    simulator = {(op, n) for op in ("resize", "fold-reconnect") for n in SIZES}
    changes = {r["case"]: (r["ops"], int(r["digest"], 16)) for r in group("allocations")}
    require(len(changes) == len(desktop) + 3, "missing allocation trials")
    for trial in TRIALS:
        for suite, keys, field in [("desktop", desktop, "windows"), ("render", render, "scale"),
                                   ("simulator", simulator, "windows")]:
            require({(r["workload"], r[field]) for r in group(suite, trial)} == keys, f"incomplete {suite}")
        for r in group("desktop", trial):
            key = f"{r['workload']}.{r['windows']}"
            require(changes[key] == (r["count"], r["changed"]), f"profile mismatch {key}")
            require(r["count"] == (256 if key.startswith("bridge-") else 1000), key)
        require(all(r["count"] == 1000 for r in group("render", trial)), "incomplete frames")
        for r in group("simulator", trial):
            edits = 2 if r["workload"] == "resize" else r["windows"]
            require(r["verified"] == 1000 and r["editsPerCommit"] == edits, "unverified simulator")
        peers = group("delegation", trial)
        require({r["peers"] for r in peers} == {6, 24, 100}, "missing authority load")
        for r in peers:
            key = f"pressure.{r['peers']}"
            require(changes[key] == (r["samples"], r["admitted"]), f"profile mismatch {key}")
            turns = r["warmups"] + r["samples"]
            require(r["pendingHighWater"] == 2 * r["peers"] and r["bufferedHighWater"] == 4 * r["peers"]
                    and r["denied"] == turns and r["issued"] == turns + r["peers"]
                    and r["cancelled"] == 2 * turns + r["peers"], "incomplete saturation")
            require(r["offered"] == r["admitted"] + r["denied"]
                    and r["admitted"] == r["verified"] + r["cancelled"] + r["unknown"]
                    and r["issued"] == r["unknown"] and r["samples"] == 512
                    and r["unresolved"] == r["staleIssues"] == r["verified"] == 0, "authority accounting")
        idle, = group("idle", trial)
        require(idle["cycles"] == 100 and idle["seconds"] == 600, "incomplete idle")
    paced, = group("paced")
    require(paced["count"] == 6000 and paced["seconds"] == 600
            and 0 <= paced["longestRun"] <= paced["misses"] <= paced["count"]
            and bool(paced["misses"]) == bool(paced["longestRun"])
            and paced["after"]["uptimeNs"] >= 600_000_000_000, "incomplete playback")
    settle, = group("settle")
    require(settle["cycles"] == 100 and settle["seconds"] == 60, "missing 60 s check")
    retention, = group("retention")
    require(len(retention["checkpoints"]) == 10 and retention["cycles"] == 1000, "missing retention")
    peers, = group("peers")
    require(peers["peers"] == peers["cycles"] == 100 and peers["remaining"] == 0
            and peers["gaps"] == peers["unknown"] == peers["cancelled"] == 10000, "subscriber cleanup")
    require(len(rows) == 3 * (len(desktop) + len(render) + len(simulator) + 3 + 1) + len(changes) + 4,
            "unexpected or duplicate rows")
    for r in rows:
        if r["suite"] == "allocations":
            require(r["allocs"] >= 0 and r["bytes"] >= 0, "negative allocations")
            continue
        readings = samples(r)
        require(all(readings[0][k] == 0 for k in COUNTERS), "absolute counter")
        if "settled" in r:
            elapsed = r["after"]["uptimeNs"] - r["settled"]["uptimeNs"]
            require(elapsed >= r.get("seconds", 60) * 1_000_000_000, "incomplete quiet interval")
        for sample in readings:
            require(0 < sample["physicalBytes"] <= sample["maxPhysicalBytes"] and sample["residentBytes"] > 0
                    and 0 <= sample["liveHeapBytes"] <= sample["heapReservedBytes"], "invalid memory")
        for a, b in zip(readings, readings[1:]):
            require(all(a[k] <= b[k] for k in COUNTERS) and a["uptimeNs"] < b["uptimeNs"], "invalid counters")
        suite = r["suite"]
        if suite in WARMUPS:
            require(r["warmups"] == WARMUPS[suite], "wrong warmup")
        suffix = "Ns" if suite in ("render", "paced") else ""
        groups = [r] if suffix else [r[k] for k in LATENCIES.get(suite, ())]
        for dist in groups:
            values = [dist[k + suffix] for k in ("p50", "p95", "p99", "max")]
            require(0 <= values[0] and sorted(values) == values, "unordered distribution")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    options = parser.add_mutually_exclusive_group(required=True)
    options.add_argument("--run", type=Path, help="run the full release cohort in a new directory")
    options.add_argument("--pack", type=Path, help="normalize existing raw test results")
    options.add_argument("--verify", type=Path, help="check an aggregate JSONL file without benchmarking")
    args = parser.parse_args()
    if args.verify:
        with args.verify.open() as data:
            rows = list(map(json.loads, data))
        verify(rows)
        print(f"PASS · {len(rows)} offline measurement records, coverage and accounting only")
    else:
        rows = list(collect(args.run or args.pack, args.run is not None))
        verify(rows)
        for row in rows:
            print(json.dumps(row, separators=(",", ":"), sort_keys=True))


if __name__ == "__main__":
    main()
