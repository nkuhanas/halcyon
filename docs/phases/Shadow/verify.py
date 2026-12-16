"""Verify provenance, trace invariants and cohort accounting independently of speed."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import subprocess
import sys

from results import DATA, HERE, MIB, counters, read, render

ROOT = HERE.parents[2]
sys.path[:0] = [str(ROOT / "tests/bench"), str(ROOT / "tests")]
import offline
import recheck
import shadow
import verify_offline
import verify_shadow

REFERENCE = "4f8672ff214d04c7cd28e7c3c494ec5120d72dad"
FIRST = "1b64aa8180fc3a3bfcd36cb0d3c0c66020b87edd"
SCENES = {"agent", "revoked", "success", "terminal", "workflow"}


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def check_archive():
    manifest = json.loads((DATA / "manifest.json").read_text())
    assert manifest["schema"] == 1 and manifest["base"] == REFERENCE and manifest["first"] == FIRST
    source = manifest["source"]
    assert re.fullmatch("[0-9a-f]{40}", source) and git("rev-parse", source + "^{tree}") == manifest["tree"]
    profiler = manifest["profiler"]
    assert re.fullmatch("[0-9a-f]{40}", profiler)
    assert git("rev-parse", profiler + "^{tree}") == manifest["profilerTree"]
    for parent, child in [(REFERENCE, FIRST), (FIRST, source), (source, profiler), (profiler, "HEAD")]:
        git("merge-base", "--is-ancestor", parent, child)
    assert set(git("diff", "--name-status", source, profiler).splitlines()) == {
        "A\ttests/bench/FrameCosts.swift", "A\ttests/bench/recheck.py", "A\ttools/profile-shadow.sh"}
    names = {"frame-costs.json", "recheck.jsonl", "desktop.jsonl", "split.txt", "delegation.txt", "previous.jsonl", "first-native.jsonl",
             "first-offline.jsonl", "offline.jsonl", "native.jsonl", "failures.txt", "interruption.json", "watchdog.json"}
    names.update(f"renders/{name}.png" for name in verify_shadow.SCENES)
    names.update(f"scenes/{name}.png" for name in SCENES)
    assert set(manifest["sha256"]) == names
    assert {p.relative_to(DATA).as_posix() for p in DATA.rglob("*") if p.is_file()} == names | {"manifest.json"}
    for name in sorted(names):
        path = DATA / name
        assert not path.is_symlink() and path.resolve().is_relative_to(DATA.resolve())
        contents = path.read_bytes()
        assert hashlib.sha256(contents).hexdigest() == manifest["sha256"][name], name
        if name.endswith(".png"):
            assert contents.startswith(b"\x89PNG\r\n\x1a\n")
            expected = (1040, 660) if name == "renders/shadow-compact.png" else (1296, 784)
            assert struct.unpack_from(">II", contents, 16) == expected, name
        else:
            assert not re.search(rb"/(?:Users|private|var|home)/|[a-f0-9]{8}-(?:[0-9a-f]{4}-){3}[a-f0-9]{12}",
                                 contents, re.I), name
    verify_shadow.check_inputs((DATA / "desktop.jsonl").read_bytes())
    verify_shadow.check_ipc((DATA / "delegation.txt").read_bytes())
    verify_shadow.check_split((DATA / "split.txt").read_bytes())
    old = (DATA / "failures.txt").read_text().splitlines()
    assert len(old) == 4 and all(s in line for line, s in zip(old, [
        "Substitution verified. Writes 3", "Reservations 0. Held 3", "Footer 26. Editor 4", "Counted 1. Attention invalidated"]))
    changed = git("diff", "--name-only", profiler, "--", "Package.swift", "apps", "packages", "integrations",
                  "tests", "tools/build.sh", "tools/profile-offline.sh", "tools/profile-shadow.sh")
    print(f"PASS · {len(names)} artifacts, source {source}, additional probes {profiler}")
    if changed:
        print("REVIEW · the working implementation has changed since measurement")
    return source


def compare_preview():
    # Separate from integrity. Host fonts and rasterization can change, but
    # debug/release agreement on this host was already mandatory upstream.
    current = verify_offline.render(ROOT / ".build/release/halcyon-preview")
    changed = sorted(name for name in SCENES if current[name] != hashlib.sha256(
        (DATA / f"scenes/{name}.png").read_bytes()).digest())
    if changed:
        print("REVIEW · simulator rendering differs from archived examples", ", ".join(changed))
    else:
        print("PASS · five simulator examples reproduced exactly")


def check_watchdog():
    report = json.loads((DATA / "watchdog.json").read_text())
    assert report["source"] == "6018130678995de3b7a68db695b5f20f3c47f02d"
    assert report["target"] == "TSan watchdog-retry" and report["failed"]["error"] == "timeout"
    failed = report["failed"]["summary"]
    assert failed["opened"] == 2 and failed["reapedGroups"] == 1
    assert failed["relativeNs"]["before"] > failed["relativeNs"]["retiring"]
    assert len(report["repeated"]) == 6
    for row in report["repeated"]:
        assert row["retry"] and row["peak"] == 1 and row["lateBuffered"] and not row["lateAccepted"]
        assert row["reapedGroups"] == row["opened"] == 2
        counts = row["totals"]
        assert counts["unresolved"] == 0 and counts["completed"] + counts["cancelled"] == counts["admitted"]
        t = row["relativeNs"]
        assert 0 < t["before"] < t["retiring"] <= t["cached"] < t["answered"] < t["cancelled"] < t["reaped"]
        assert t["drain"] <= t["drainingRead"] < t["drainingAnswer"] < t["reaped"] <= t["replacement"]
    print("CHECKED · one R1 Thread Sanitizer timeout and six independent same-build passes")


def check_frames():
    data = json.loads((DATA / "frame-costs.json").read_text())
    assert (data["warmups"], data["scale"], data["hz"], data["all"]["count"]) == (120, 2, 10, 6000)
    assert 0 <= data["misses"] <= 6000
    assert 0 <= data["slowestFull"] <= data["slowestCount"] == 60
    assert data["partial"]["count"] >= 4500 and data["full"]["count"] > 0
    for key in ("count", "textDraws"):
        assert data["full"][key] + data["partial"][key] == data["all"][key]
    for field in ("reduceNs", "drawNs", "totalNs", "threadCPUNs", "textNs", "shapeNs", "areaPPM"):
        for group in ("all", "partial", "full"):
            shadow.check_dist(data[group][field])
        assert data["all"][field]["max"] == max(data[g][field]["max"] for g in ("partial", "full"))
    assert data["full"]["areaPPM"]["p50"] == data["all"]["areaPPM"]["max"] == 1_000_000
    for group in ("full", "partial"):
        record = data[group]
        assert 0 < record["textNs"]["max"] <= record["drawNs"]["max"] <= record["totalNs"]["max"]
        assert 0 < record["reduceNs"]["max"] <= record["totalNs"]["max"]
    return data


def check_cohorts():
    previous, first_native, first_offline, native, candidate = (
        read(DATA / (name + ".jsonl")) for name in
        ("previous", "first-native", "first-offline", "native", "offline"))
    partial = json.loads((DATA / "interruption.json").read_text())
    completed = partial.pop("completedBeforeInterruption")
    assert partial == {"source": FIRST, "interrupted": "ipc", "trial": 1, "exit": 1,
                       "processErrors": ["timeout", "timeout", "disconnected"], "completedIPCRecords": 0}
    assert [r["suite"] for r in completed] == ["inventory"] * 8 + ["draft"] * 3 + ["profile"] * 4
    for row in completed:
        assert row["trial"] == 1
        shadow.bounded(row)
        shadow.check_task(row)
    shadow.verify(previous, reference=True)
    for collection in (first_native, native):
        shadow.verify(collection)
    assert all(r.get("maxSeedAgeNs", 0) > 0 for r in native if r["suite"] == "stationary")
    for collection in (first_offline, candidate):
        offline.verify(collection)
    repeated = read(DATA / "recheck.jsonl")
    recheck.verify(repeated, candidate)
    frames = check_frames()
    assert (HERE / "distributions.md").read_text() == render(native, candidate, previous, first_native, repeated, frames)
    print("PASS · reviewed comparison, two independent release cohorts, distributions, terminals and scope")
    return native, candidate, first_native, first_offline, repeated


def targets(native, candidate):
    """Only apply the budgets to named measured intervals. No native-frame proxy."""
    misses = {}

    def require(name, ok):
        if not ok:
            misses[name] = misses.get(name, 0) + 1

    for r in native:
        suite = r["suite"]
        if suite == "ipc":
            tier = "IPC/" + str(r["clients"])
            admission = r["brokerNs"]["sendToAdmission"]
            require(tier + "/admit", admission["p95"] < 1_000_000 and admission["p99"] <= 3_000_000)
            require(tier + "/preempt", r["brokerNs"]["ownerSendToFence"]["p99"] <= 5_000_000)
            for series in [r["clientNs"]["scopedProjection"], *r["readerNs"]]:
                require(tier + "/warm", series["p95"] < 20_000_000 and series["p99"] < 50_000_000)
        elif suite.startswith("active-") or suite == "stationary":
            cost = counters(r)
            steady, peak, cpu = {30: (48, 80, 2), 150: (80, 128, 6), 1000: (128, 192, 15)}[r["windows"]]
            require(suite + "/memory", cost["physical"] <= steady and cost["peak"] <= peak)
            if suite == "stationary":
                require(suite + "/cpu", cost["cpu"] <= 0.2)
                require(suite + "/wakeups", cost["interrupts"] <= 1)
            else:
                require(suite + "/cpu", cost["cpu"] <= cpu)
                require(suite + "/wakeups", r["after"]["interrupts"] <= 1.1 * r["batches"] * r["hintsPerBatch"])
                if r["windows"] == 30:
                    for k in ("hintToInvalidationNs", "seedToPublicationNs", "hintToFreshNs"):
                        require(suite + "/" + k, r[k]["p95"] <= 10_000_000)
                if r["windows"] == 1000:
                    require(suite + "/task-power", cost["mW"] <= 250)
        elif suite == "draft":
            require("draft/" + r["operation"], r["p95Ns"] <= 500_000)
    for r in candidate:
        suite = r["suite"]
        if suite == "desktop" and r["workload"].startswith("planner-"):
            limit = {30: 500_000, 150: 1_000_000, 1000: 2_000_000}[r["windows"]]
            require(f"{r['workload']}/{r['windows']}", r["latencyNs"]["p95"] <= limit)
        if suite in ("peers", "settle", "idle", "retention"):
            warm = r["warm"]["physicalBytes"]
            require(suite + "/retention", r["after"]["physicalBytes"] - warm <= max(4 * MIB, 0.1 * warm))
        if suite == "idle":
            cost = counters(r)
            require("paused/cpu", cost["cpu"] <= 0.3)
            require("paused/wakeups", cost["interrupts"] <= 2)
            require("paused/footprint", cost["physical"] <= 64)
        if suite == "delegation":
            require(f"synthetic/{r['peers']}/preempt", r["preemptNs"]["p99"] <= 5_000_000)
    return misses


def main():
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-targets", action="store_true", help="exit 2 for candidate subset misses")
    parser.add_argument("--compare-preview", action="store_true", help="compare private renders from the release build")
    args = parser.parse_args()
    check_archive()
    if args.compare_preview:
        compare_preview()
    check_watchdog()
    native, candidate, early_native, early_offline, repeated = check_cohorts()
    print("First implementation · comparison only", targets(early_native, early_offline))
    issues = targets(native, candidate)
    extra = targets([], repeated)
    print("Desktop recheck · ten repeats", extra or "no misses")
    if issues or extra:
        print("MEASURED TARGET MISSES · initial candidate intervals", issues)
        if args.require_targets:
            raise SystemExit(2)
    else:
        print("PASS · measured candidate subset only")
    print("OUTSIDE THESE GATES · visible cadence, real providers, desktop effects, system power and historical R1 misses")


if __name__ == "__main__":
    main()
