"""Offline checks of the separate corrective aggregates using the unchanged R1 gates."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "tests"))
import evidence as r1

FOLDER = HERE / "measurements"
STANDARD = {"isolated": 60, "recheck": 12, "mixed": 18, "active": 30}


def cleanup(rows):
    for retry, name in enumerate(("watchdog-stop", "watchdog-retry")):
        cohort = r1.one(rows, name)
        totals = cohort["sum"]
        assert totals["admitted"] == totals["offered"] == totals["completed"] + totals["cancelled"]
        assert totals["rejected"] == totals["unresolved"] == totals["terminal"] == 0
        assert totals["cancelled"] == (60, 30)[retry] and cohort["reapedGroups"] == 30 * (1 + retry)
        assert all(m["n"] == 30 for m in cohort["ms"].values())
        r1.target(name + "/stall", cohort["ms"]["cache"]["max"] < 250)
        example = r1.one(rows, name + "-order")
        assert example["peak"] == 1 and not example["lateAccepted"]
        assert example["lateBuffered"] == example["retry"] == bool(retry)
        assert example["opened"] == example["reapedGroups"] == 1 + retry
        t = example["relativeNs"]
        assert 0 < t["before"] < t["retiring"] <= t["cached"] < t["answered"] < t["cancelled"] < t["reaped"]
        assert t["drain"] + 90_000_000 <= t["reaped"]
        if retry:
            assert t["retiring"] + 480_000_000 < t["drain"] <= t["drainingRead"]
            assert t["drainingRead"] < t["drainingAnswer"] < t["reaped"] <= t["replacement"]
            r1.target(name + "/drain", cohort["ms"]["duringDrain"]["max"] < 250)
        else:
            assert t["drain"] <= t["cached"] and t["cancelled"] <= t["stop"] < t["closed"] < t["reaped"]


def interaction(rows):
    idle = [r for r in rows if r["case"] == "idleHost"]
    assert [r["trial"] for r in idle] == list(range(3))
    for r in idle:
        m = r["metrics"]
        assert m["elapsedS"] >= 600 and r["extraRefresh"] == 0 and r["fdAfter"] <= r["fdBefore"]
        r1.target("idleHost/idle", m["withExitedChildrenPct"] <= .2 and m["interruptsPerS"] <= 1)
        r1.target("idleHost/physical", m["physMiB"] <= 48)
    startup = [r for r in rows if r["case"] == "startup"]
    assert [r["version"] for r in startup] == ["baseline", "candidate"]
    for r in startup:
        assert r["elapsedMs"]["n"] == r["cliCpuMs"]["n"] == 200 and r["warmups"] == 10
        assert not (r["totals"]["cancelled"] or r["totals"]["rejected"] or r["totals"]["undelivered"])
    r1.target("startup/cli", startup[1]["elapsedMs"]["p95"] <= 100)
    owner = [r for r in rows if r["case"] == "owner"]
    assert Counter((r["level"], r["mode"], r["trial"]) for r in owner) == Counter(
        (tier, mode, run) for tier in (0, 1) for mode in ("alone", "watch", "poll") for run in range(3))
    for r in owner:
        i, mode = r["level"], r["mode"]
        assert r["clients"] == (1 if mode == "alone" else r1.TIERS[i])
        assert (r["backgroundChanges"] > 0) == (mode == "watch")
        assert r["receivedHints"] == 1000 * 10**i and r["injectionLateMs"]["n"] == 1000
        assert not r["totals"]["cancelled"] and not r["totals"]["undelivered"]
        assert r["totals"]["rejected"] == r["setupRejections"]
        assert all(m["n"] == 100 for m in r["ownerMs"].values())
        label = f"owner/{i}/{mode}"
        r1.response(label, i, r["ownerMs"])
        r1.target(label + "/cpu", r["observer"]["withExitedChildrenPct"] <= (2, 6)[i])


def main():
    if not __debug__:
        raise RuntimeError("qualification requires assertions")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-targets", action="store_true")
    args = parser.parse_args()
    meta = json.loads((FOLDER / "manifest.json").read_text())
    assert meta["source"] == "8349b00c293617a713d9d0620fdb57671f66d586"
    assert meta["baseline"] == "4d6c1a679602f33092754dc827a69ad20b6e5b0b"
    assert set(meta["binarySHA256"]) == {"halcyon", "halcyon-check", "baseline-check"}
    assert all(re.fullmatch("[0-9a-f]{64}", d) for d in meta["binarySHA256"].values())
    assert re.fullmatch("[0-9a-f]{64}", meta["ownerRunnerSHA256"])
    counts = {**STANDARD, "cleanup": 4, "interaction": 23}
    checks = {**r1.CHECK, "cleanup": cleanup, "interaction": interaction}
    assert set(meta["sha256"]) == {k + ".jsonl" for k in counts}
    r1.negative_checks()
    for suite, count in counts.items():
        path = FOLDER / (suite + ".jsonl")
        assert hashlib.sha256(path.read_bytes()).hexdigest() == meta["sha256"][path.name]
        rows = r1.rows(path)
        assert len(rows) == count
        for row in rows:
            r1.audit(row)
        checks[suite](rows)
        print(suite, "corrective aggregates checked", count)
    if r1.MISSES:
        print("MEASURED TARGET MISSES (trial counts)", dict(sorted(r1.MISSES.items())))
        if args.require_targets:
            raise SystemExit(2)
    print("Offline aggregate consistency only. R1 acceptance is a separate decision.")


if __name__ == "__main__":
    main()
