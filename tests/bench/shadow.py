"""Repeatable, private-bitmap and synthetic-client qualification. No app loop.

Raw task counters stay in an ignored scratch directory. Only relative counters
and aggregate distributions go to stdout. The earlier offline.py collector is
kept independent for the original 247-row workload.
"""

import argparse
import json
from pathlib import Path
import re
import subprocess as sub
import sys

import offline


ROOT = offline.ROOT
BIN = offline.BIN
BASE = "4f8672ff214d04c7cd28e7c3c494ec5120d72dad"
TRIALS = (1, 2, 3)
ACTIVITY = range(1, 11)
HINTS = {30: 25, 150: 250, 1000: 2500}
PROFILES = {"playback-full-2x", "playback-damage-2x", "shadow-resize-2x", "shadow-resize-damage-2x"}
RENDER = {("two-rails", 2), ("full-frame", 1), ("full-frame", 2),
          ("step-and-render", 2), ("owner-click", 2), ("owner-click-while-agent-held", 2)}
SAMPLES = set(offline.COUNTERS) | {
    "residentBytes", "physicalBytes", "maxPhysicalBytes", "liveBlocks", "liveHeapBytes", "heapReservedBytes",
}
CLIENT = {"authenticatedAdmission", "cancel", "newConnectionAndEnrollment", "ownerInput", "ownerRevoke",
          "scopedProjection", "verifiedLayout", "clockPair"}
SERVER = {"enrollmentAdmission", "fenceToCleanup", "ownerSendToDequeue", "ownerSendToFence", "peerAuthentication",
          "planAdmitIssueVerify", "planAndAdmit", "primaryRequestToDequeue", "requestToDequeue", "responseToKernel",
          "revokeToFence", "sendToAdmission"}


def jobs(reference):
    if reference:
        for trial in TRIALS:
            yield "render", trial, ["halcyon-preview", "--benchmark"]
        yield "paced", 1, ["halcyon-preview", "--paced", "600"]
        return
    for i in TRIALS:
        yield "inventory", i, ["halcyon-inventory-check", "benchmark"]
        yield "draft", i, ["halcyon-shadow-check", "benchmark"]
        yield "profile", i, ["halcyon-preview", "--profile"]
        # Reverse the pair in trial two. No other load generator runs during it.
        pair = [("ipc", []), ("direct", ["uncached"])]
        for suite, args in (pair if i != 2 else reversed(pair)):
            yield suite, i, ["halcyon-delegation-ipc-check", "benchmark", *args]
    for i in ACTIVITY:
        for size in (HINTS if i % 2 else reversed(HINTS)):
            yield "active-" + str(size), i, ["halcyon-inventory-check", "activity", "60", str(size)]
    for i in TRIALS:
        yield "stationary", i, ["halcyon-inventory-check", "idle", "600"]


def source(path):
    if sub.check_output(["git", "status", "--porcelain"], cwd=path):
        raise ValueError("Use a clean checkout for a timing cohort")
    return sub.check_output(["git", "rev-parse", "HEAD"], text=True, cwd=path).strip()


def collect(folder, reference, run):
    project = reference or ROOT
    if run:
        sha = source(project)
        if reference and sha != BASE:
            raise ValueError("Wrong reviewed tree")
        print(f"Release source {sha}", file=sys.stderr)
        folder.mkdir(mode=0o700, parents=True, exist_ok=False)
        command = ["tools/build.sh", "release"] + (["halcyon-preview"] if reference else [])
        sub.run(command, cwd=project, check=True, stdout=sys.stderr)
    for suite, trial, job in jobs(reference):
        path = folder / f"{suite}-{trial}.jsonl"
        if run:
            print(f"{suite} trial {trial}", file=sys.stderr, flush=True)
            binary = project / ".build/release" / job[0]
            with path.open("x") as output:
                sub.run([binary, *job[1:]], cwd=project, stdin=sub.DEVNULL, stdout=output, check=True, timeout=780)
        with path.open() as raw:
            for row in map(json.loads, raw):
                samples = offline.samples(row)
                for sample in reversed(samples):
                    for k in offline.COUNTERS:
                        sample[k] -= samples[0][k]
                yield dict(row, suite=suite, trial=trial)
    if run and source(project) != sha:
        raise ValueError("Source changed during qualification")


def check_dist(dist, count=None, suffix=""):
    values = [dist[key + suffix] for key in ("p50", "p95", "p99", "max")]
    assert 0 <= values[0] and sorted(values) == values, values
    if count is not None:
        assert dist["count"] == count > 0, (dist, count)


def check_task(r):
    a, b = r["before"], r["after"]
    for sample in (a, b):
        assert sample.keys() == SAMPLES
        assert 0 < sample["physicalBytes"] <= sample["maxPhysicalBytes"] and sample["residentBytes"] > 0
        assert 0 <= sample["liveHeapBytes"] <= sample["heapReservedBytes"]
    assert all(a[k] == 0 <= b[k] for k in offline.COUNTERS) and b["uptimeNs"] > 0
    if "seconds" in r:
        assert b["uptimeNs"] >= r["seconds"] * 1_000_000_000


def check_ipc(row):
    n = row["iterations"]
    clients = row["clients"]
    assert row["warmups"] == 32 and n == 1024 and clients in (1, 6)
    assert row["cachedEncoding"] == (row["suite"] == "ipc")
    assert row["peerHighWater"] == clients and 0 < row["peerBytesHighWater"] <= 131_072
    assert row["readers"] == len(row["readerNs"]) == (4 if clients == 6 else 0)
    assert row["stalled"] == int(clients == 6)
    assert row["offered"] == row["admitted"] == n * 3
    assert row["verified"] == n and row["cancelled"] == 2 * n
    assert row["rejected"] == row["unknown"] == row["lateSends"] == row["unresolved"] == row["skippedSamples"] == 0
    assert row["clientNs"].keys() == CLIENT and row["brokerNs"].keys() == SERVER
    for key, item in row["clientNs"].items():
        check_dist(item, n * (2 if key == "authenticatedAdmission" else 1))
    count = row["projectionsUnderLoad"]
    assert sum(series["count"] for series in row["readerNs"]) == count
    for series in row["readerNs"]:
        check_dist(series, series["count"])
    # Kernel buffer size determines how many of a stalled reader's 32
    # answers can cross intact before one is blocked. One request is still
    # in flight at revocation. Only complete frames count as kernel sends.
    sent = row["brokerNs"]["responseToKernel"]["count"]
    k = sent - (n * 7 + count)
    assert (0 <= k < 32) if row["stalled"] else k == 0
    # One cold encode on each traffic reader and the blocked reader.
    hits = count - row["readers"] + k if row["cachedEncoding"] else 0
    assert row["cacheHits"] == hits
    expected = {"primaryRequestToDequeue": n * 6, "requestToDequeue": n * 6 + count + k + row["stalled"],
                "responseToKernel": sent, "planAndAdmit": 2 * n, "sendToAdmission": 2 * n}
    for key, item in row["brokerNs"].items():
        if key == "ownerSendToDequeue":
            assert item["count"] >= n * 4
            check_dist(item)
        else:
            check_dist(item, expected.get(key, n))
    for phase in ("busy", "idle"):
        group = row[phase]
        assert group["elapsedNs"] > 0
        assert group["clients"]["processes"] == clients
        assert group["broker"]["processes"] == group["owner"]["processes"] == 1
        assert group["total"]["processes"] == clients + 2
        for key, value in group["total"].items():
            assert value == sum(group[name][key] for name in ("clients", "broker", "owner"))
        for name in ("clients", "broker", "owner", "total"):
            item = group[name]
            assert 0 < item["physicalBytes"] <= item["sumLifetimePeakBytes"] and item["residentBytes"] > 0


def bounded(data):
    """No free-form strings, timestamps, machine identifiers or source payloads."""
    if isinstance(data, dict):
        for k, v in data.items():
            assert re.fullmatch("[A-Za-z][A-Za-z0-9]*", k)
            if isinstance(v, str):
                assert k in {"suite", "workload", "operation"} and re.fullmatch("[A-Za-z0-9-]{1,50}", v)
            else:
                bounded(v)
    elif isinstance(data, list):
        for element in data:
            bounded(element)
    else:
        assert isinstance(data, int) and data >= 0


def verify(rows, reference=False):
    assert __debug__
    sizes = {"inventory": 8, "draft": 3, "profile": 4, "ipc": 2, "render": 6}
    groups = {(s, i): sizes.get(s, 1) for s, i, _ in jobs(reference)}
    assert len(rows) == sum(groups.values())
    index = {k: [] for k in groups}
    for row in rows:
        bounded(row)
        index[row["suite"], row["trial"]].append(row)
        if row["suite"] in ("ipc", "direct"):
            check_ipc(row)
        else:
            check_task(row)
    for (suite, trial), count in groups.items():
        group = index[suite, trial]
        assert len(group) == count
        if suite == "render":
            assert {(r["workload"], r["scale"]) for r in group} == RENDER
            for r in group:
                check_dist(r, suffix="Ns")
                assert r["warmups"] == 48 and r["count"] == 1000
        elif suite == "paced":
            r, = group
            check_dist(r, suffix="Ns")
            assert r["warmups"] == 120 and r["count"] == 6000 and r["seconds"] == 600
            assert r["workload"] == "playback-10Hz-2x"
            assert 0 <= r["longestRun"] <= r["misses"] <= r["count"]
        elif suite in ("ipc", "direct"):
            assert {r["clients"] for r in group} == ({1, 6} if suite == "ipc" else {6})
        elif suite == "inventory":
            moves = [r for r in group if r["workload"] == "inventory-move"]
            assert len(moves) == 3 and {r["windows"] for r in moves} == HINTS.keys()
            by_consumer = {(r["workload"], r["consumers"]): r for r in group if r not in moves}
            assert set(by_consumer) == {("rail-isolated", 24), *(("rail-shared", n) for n in (1, 2, 24, 100))}
            for r in group:
                check_dist(r["latencyNs"])
                check_dist(r["threadCPUNs"])
                assert r["warmups"] == 32 and r["applications"] * 5 == r["windows"]
                if r in moves:
                    assert r["count"] == r["reads"] == r["changed"] == 256 and r["samples"] == r["windows"] * 512
                else:
                    copies = 24 if r["workload"] == "rail-isolated" else 1
                    assert r["reads"] == 31 * copies and r["samples"] == 92 * copies
                    assert r["count"] == 512 and r["changed"] == r["consumers"] * 11 * 512
        elif suite == "profile":
            assert {r["workload"] for r in group} == PROFILES
            for r in group:
                for key in ("total", "reduce", "draw", "text", "shape", "clockPair"):
                    check_dist(r[key], suffix="Ns")
                assert r["warmups"] == 120 and r["count"] == r["fullFrames"] + r["partialFrames"] == 1200
                assert r["scale"] == 2 and 0 < r["textDraws"] and 0 < r["cachedLines"] <= 1024
                assert 0 < r["damagePPM"] <= 1_000_000
                if r["workload"] == "playback-damage-2x":
                    assert r["partialFrames"] >= 900
                elif r["workload"] == "shadow-resize-damage-2x":
                    assert r["partialFrames"] == r["count"]
                else:
                    assert r["partialFrames"] == 0
        elif suite == "draft":
            assert {r["operation"] for r in group} == {"split", "resize", "solo"}
            for r in group:
                assert r["warmups"] == 128 and r["n"] == 4096
                check_dist(r, suffix="Ns")
        elif suite.startswith("active-"):
            r, = group
            assert suite == f"active-{r['windows']}" and r["workload"] == "fixture-activity"
            assert r["hintsPerBatch"] == HINTS[r["windows"]] and r["applications"] * 5 == r["windows"]
            assert r["warmups"] == 4 and r["seconds"] == 60 and r["batches"] == 240
            assert 0 < r["fresh"] <= r["reads"] and r["fresh"] + r["combined"] == r["batches"]
            assert r["gaps"] >= r["fresh"] if r["windows"] > 30 else r["gaps"] == 0
            for key in ("hintToInvalidationNs", "hintToFreshNs", "seedToPublicationNs", "burstDeliveryNs"):
                check_dist(r[key])
        else:
            r, = group
            assert suite == "stationary" and r["workload"] == "fixture-idle"
            assert r["seconds"] == 600 and r["windows"] == 30 and r["consumers"] == 1
            assert r["changed"] >= r["reads"] >= r["seconds"] // 6 - 1
            assert r["samples"] >= r["reads"]
            if "maxSeedAgeNs" in r:
                assert 0 < r["maxSeedAgeNs"] < 6_000_000_000


def main():
    if not __debug__:
        raise SystemExit("Use Python with assertions enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--run", type=Path, help="collect a full cohort into a new private directory")
    action.add_argument("--pack", type=Path, help="renormalize a completed raw cohort")
    action.add_argument("--verify", type=Path, help="verify a normalized JSONL cohort")
    parser.add_argument("--reference", type=Path, help=f"baseline checkout at {BASE}, used only during --run")
    args = parser.parse_args()
    if args.verify:
        rows = list(map(json.loads, args.verify.read_text().splitlines()))
        verify(rows, bool(args.reference))
        print(f"PASS · {len(rows)} {'reference' if args.reference else 'shadow'} records and bounded counters")
        return
    reference = args.reference.resolve() if args.reference else None
    rows = list(collect(args.run or args.pack, reference, args.run is not None))
    verify(rows, bool(reference))
    for row in rows:
        print(json.dumps(row, sort_keys=True, separators=(",", ":")))


if __name__ == "__main__":
    main()
