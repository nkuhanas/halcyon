"""Check recorded aggregate consistency, or assess a private rerun without writing into Git.

Numerical misses are reported even when the archive is internally consistent.
--require-targets also exits nonzero on measured budget misses. No check here
can certify a permission, infer a missing measurement or approve a release.
"""
import argparse
from collections import Counter
import hashlib
import json
import math
from pathlib import Path
import re

ARCHIVE = Path(__file__).resolve().parents[1] / "docs/phases/R1/evidence"
TIERS = (6, 24, 100)
SUITES = ("live", "isolated", "active", "mixed", "graphics", "recheck")
MISSES = Counter()


def rows(path):
    return [json.loads(line) for line in path.read_text().splitlines()]


def raw(folder, suite):
    # Filenames are qualification cases. Only aggregate lines, never transcripts.
    if suite == "isolated":
        for r in rows(folder/"costs"):
            yield dict(case="core" if "level" in r else "pressure", **r)
        for name in ["isolated", "overload", "churn"]:
            yield from rows(folder/name)
        for i in range(3):
            for mode in ("pace", "reuse-pace", "burst", "reuse-burst"):
                for r in rows(folder/f"{mode}-{i}"):
                    yield dict(trial=i, **r)
        for i, r in enumerate(rows(folder/"capabilities")):
            yield dict(trial=i//4, **r)
    elif suite == "recheck":
        for i, r in enumerate(rows(folder/"capabilities")):
            yield dict(trial=i//4, **r)
    elif suite == "live":
        for name in ("smoke", "faults", "ownership", "latencies", "resources", "rates", "watched", "absence", "idle"):
            for r in rows(folder/name):
                yield dict(suite=name, **r)
    elif suite == "graphics":
        for name in ("offscreen", "semantics", "interfaces", "browser", "terminal", "scenario"):
            for i, r in enumerate(rows(folder/name)):
                trial = i//2 if name in {"offscreen","terminal"} else i
                case = name+"Exit" if name == "terminal" and "serverExited" in r else name
                yield {"case": case, "trial": trial, **r}
    else:
        yield from rows(folder/suite)


def one(data, case):
    found = [r for r in data if r["case"] == case]
    assert len(found) == 1, (case, len(found))
    return found[0]


def target(name, ok):
    if not ok:
        MISSES[name] += 1


def account(t):
    assert all(type(x) is int and x >= 0 for x in t.values())
    assert t["offered"] == t["admitted"] + t["rejected"]
    assert t["admitted"] == t["completed"] + t["cancelled"]
    assert t["unresolved"] == t["terminal"] == 0
    assert t["peakQueued"] <= 32 and t["peak"] <= 128
    assert 0 <= t["undelivered"] <= t["admitted"]


def audit(record):
    if isinstance(record, dict):
        for name, value in record.items():
            assert re.fullmatch(r"[A-Za-z][A-Za-z0-9]{0,48}", name), name
            assert name.lower() not in {"pid", "uid", "user", "uuid", "host", "path", "title", "text",
                                        "address", "cursor", "token", "url", "label", "id", "key", "name"}, name
            if name in ("allOps", "totals"):
                account(value)
            if name in ("peakBytes","highBytes"):
                assert 0 <= value <= 16*1024**2
            audit(value)
        if "p50" in record:
            seq = [record[k] for k in ("p50","p95","p99","max") if k in record]
            assert min(seq) >= 0 and sorted(seq) == seq and record.get("n",record.get("count",0)) > 0
    elif isinstance(record, list):
        for value in record:
            audit(value)
    elif isinstance(record, str):
        assert record in ("gap/seed/end","change/end") or re.fullmatch(r"[A-Za-z][A-Za-z0-9-]{0,47}", record)
    else:
        assert record is None or (isinstance(record, (float,int)) and math.isfinite(record))


def live(data):
    bracket = one(data, "bracket")
    assert bracket["owners"] == 20 and bracket["topologyCount"] >= 1
    assert not bracket["completeMembership"] and bracket["windows"] == "incomplete"
    assert all(bracket[k] == "publicationMatch" for k in ("focus", "assignment", "visibility"))
    assert bracket["occupancy"] == "reportedCountsMatch"
    assert one(data, "cli")["nestedWrites"] == "rejected"
    assert one(data, "reconnect")["previousCursor"] == "gap/seed/end"
    assert one(data, "parentExit")["retired"] == 3
    launch = one(data, "launchSample")
    assert launch["worker"] and launch["subscription"] and 0 <= launch["sampledVersions"] <= 4
    race = one(data, "election")
    assert race["observers"] == 1 and race["contenders"] == 1 + race["rejectedOwners"] == 12
    finite = one(data, "finiteRace")
    assert sum(finite["outcomes"].values()) == finite["attempts"] and finite["collector"] == "absent"
    assert one(data, "killedOwner")["exited"] == one(data, "hangup")["exited"] == 3
    for name in ("suspendedWorker", "killedWorker"):
        assert one(data, name)["oldTreeExited"] == 2
    assert one(data, "staleEndpoint")["oneShot"] == "recovered"
    assert one(data, "killedWorker")["sourceGaps"] >= 2
    stall = one(data, "suspendedWorker")["cachedCliMs"]
    assert stall["n"] >= 20
    target("live/stall", stall["max"] < 250)
    controls = [r for r in data if r["case"] == "independence"]
    assert {r["suite"] for r in controls} == {"smoke","faults","ownership","latencies","resources","rates","watched","absence"}
    assert all((r["originalWM"],r["originalBar"],r["configBytes"]) == ("responsive","running","unchanged")
               for r in controls)
    assert one(data, "consoleUnknown")["access"] == "unauthorized"
    denied = one(data, "coldUnavailable")
    assert denied["cliMs"]["n"] == sum(denied["reasons"].values()) == 30
    target("live/denied", denied["cliMs"]["max"] <= 2000)
    circuit = one(data,"circuit")
    assert circuit["autoAttempts"] == 4 and circuit["withDemand"] == 5 and circuit["helpersAfterFailure"] == 0
    target("live/circuit", circuit["cachedMs"] < 250)
    assert one(data,"railDenied")["occupancy"] == "unknown"
    cold = one(data, "cold")
    warm = one(data, "warm")
    fresh = one(data, "fresh")
    batch = one(data, "batch")
    for row, sample, minimum in [(cold,cold["cliMs"],30), (warm,warm["completedMs"]["client"],1000),
                                (fresh,fresh["cliMs"],30)]:
        assert sample["n"] == sum(row["quality"].values()) >= minimum
        assert row["quality"].get("verified", 0) == 0
    assert batch["count"] == sum(batch["quality"].values()) == batch["perReadMs"]["n"]+1 >= 1000
    target("live/cold", cold["cliMs"]["max"] <= 2000)
    timing = warm["completedMs"]
    target("live/warm", timing["client"]["p95"] < 20 and timing["client"]["p99"] < 50)
    target("live/invocation", timing["invocation"]["p95"] <= 100)
    target("live/admit", timing["admitted"]["p95"] < 1 and timing["admitted"]["p99"] <= 3)
    target("live/batch", batch["perReadMs"]["p95"] < 20 and batch["perReadMs"]["p99"] < 50)
    memory = one(data, "resources")
    assert memory["descriptorEnd"] <= memory["descriptorBaseline"]
    target("live/peak", memory["peakSample"]["physMiB"] <= 80 and memory["cliMaxMiB"] <= 24)
    rates = [r for r in data if r["case"] == "frequency"]
    assert [(r["mode"],r["period"]) for r in rates] == [
        ("absent",0), ("idle",0), ("demand",1), ("explicit",5), ("explicit",1)]
    assert rates[1]["refreshes"] == 0 and all(r["sourceGaps"] == 0 for r in rates[1:])
    watch = one(data, "passiveStream")
    assert watch["events"]["seed"] == watch["events"]["end"] == 1
    assert watch["events"].get("change",0) == watch["decodedMs"]["n"] and not watch["sourceGaps"] and not watch["clientGaps"]
    assert watch["tree"]["elapsedS"] >= watch["seconds"] == 60
    idle = [r for r in data if r["case"] == "idle"]
    assert [r["run"] for r in idle] == [0,1,2]
    for r in idle:
        t = r["tree"]
        assert t["elapsedS"] >= 600 and r["reads"] == r["sourceGaps"] == 0 and len(r["perTask"]) == 3
        target("live/idle", t["withExitedChildrenPct"] <= .2 and t["interruptsPerS"] <= 1)
        target("live/steady", t["physMiB"] <= 48)
    print(f'Live: {cold["cliMs"]["n"]} cold, {timing["client"]["n"]} warm, '
          f'{fresh["cliMs"]["n"]} forced, {batch["count"]} leased, 3 idle periods')


def response(label, level, ms):
    target(label + "/warm", ms["elapsed"]["p95"] < (50 if level == 2 else 20))
    if level < 2:
        # Small diagnostic runs have only 20 results per action. Check p95
        # independently, without inventing a p99 for those samples.
        has_tail = ms["elapsed"]["n"] >= 100
        if has_tail:
            target(label + "/warm-p99", ms["elapsed"]["p99"] < 50)
        target(label + "/admit", ms["admit"]["p95"] < 1 and (not has_tail or ms["admit"]["p99"] <= 3))


def isolated(data):
    core = [r for r in data if r["case"] == "core"]
    assert [r["level"] for r in core] == [0,1,2]
    assert all(r["lookupNs"]["count"] == r["reductionNs"]["count"] == 4096 for r in core)
    target("isolated/lookup", core[0]["lookupNs"]["p95"] <= 50_000 and core[0]["lookupNs"]["p99"] <= 250_000)
    pressure = one(data,"pressure")
    assert pressure["totals"]["offered"] == 153600 and not pressure["obsoleteIssued"]
    assert pressure["acceptedPerActivePrincipalMin"] > 0 and pressure["preemptToLastInvalidationNs"]["count"] == 1200
    target("isolated/preempt", pressure["preemptToLastInvalidationNs"]["p99"] <= 5_000_000)
    assert one(data,"spoof")["clientSentBytes"] == 0 and one(data,"authority")["rejectedPeers"] == 1
    assert one(data,"cache")["bankSlots"] == 10 and one(data,"incidents")["sourceGaps"] == 2
    assert one(data,"streams")["timeout"] >= 1
    target("isolated/stall", one(data,"stalled")["cliMs"]["max"] < 250)
    overload = one(data, "overload")
    assert overload["admitted"] == 24 and overload["admitted"] + overload["busy"] == overload["population"] == 64
    target("isolated/cache", overload["cachedMs"] < 250)
    churn = one(data, "churn")
    assert churn["cycles"] == churn["clients"] == 100 and churn["settled"] >= 60
    assert churn["totals"]["cancelled"] == churn["gaps"] == 10500 and churn["fdBase"] >= churn["fdFinal"]
    target("isolated/retention", churn["growthMiB"] <= max(4, .1*churn["base"]))
    burst = [r for r in data if r["case"] == "burst"]
    assert len(burst) == 48
    for action, expected in [("snapshot", [(n,p) for n in range(3) for p in (False,True)]),
                             ("capabilities", [(0,True), (1,True)])]:
        trials = [r for r in burst if r["action"] == action]
        assert Counter((r["level"],r["paced"],r["reuse"],r["trial"]) for r in trials) == Counter(
            (n,p,u,i) for n,p in expected for u in (False,True) for i in range(3))
        for r in trials:
            level = r["level"]
            assert r["clients"] == TIERS[level]
            assert r["offered"] == r["completed"] + r["rejected"] + r["failed"] >= 1000
            assert r["completed"] == r["successMs"]["elapsed"]["n"]
            assert r["failed"] == r["allOps"]["undelivered"] == 0
            assert r["servedClients"] == r["clients"] and r["minCompleted"] > 0
            label = "/".join((action,str(level),"paced" if r["paced"] else "burst",
                              "reuse" if r["reuse"] else "connect"))
            target(label + "/rejections", not r["rejected"])
            if "paired" in r:
                validate_stages(r)
            response(label, level, r["successMs"])
        print(action, "offers / completed / rejected / failed",
              *(sum(r[k] for r in trials) for k in ("offered","completed","rejected","failed")))


def active(data):
    assert len(data) == 30 and all(r["case"] == "active" for r in data)
    assert Counter((r["level"],r["run"]) for r in data) == Counter(
        (level,run) for level in range(3) for run in range(10))
    for i, n in enumerate(TIERS):
        group = [r for r in data if r["level"] == i]
        for r in group:
            t = r["observer"]
            assert t["elapsedS"] >= 60 and r["clients"] == r["seeds"] == n and r["batches"] == 6000
            assert r["receivedHints"] == r["offeredHints"] == 6000*10**i
            assert r["changes"] == r["publicationToDecodeMs"]["n"] > 0 and r["minChanges"] > 0
            assert r["clientGaps"] == r["sourceGaps"] == r["totals"]["cancelled"] == 0
            assert r["totals"]["undelivered"] == 0 and r["totals"]["rejected"] == r["setupRejections"]
            target(f"active/{i}/tail", r["backlogHints"] == 0)
            target(f"active/{i}/cpu", t["withExitedChildrenPct"] <= (2,6,15)[i])
            target(f"active/{i}/memory", t["physMiB"] <= (48,80,128)[i]
                   and t["sumIndividualPeaksMiB"] <= (80,128,192)[i])
            target(f"active/{i}/wakes", t["interrupts"]+t["childInterrupts"] <= 1.1*r["offeredHints"])
            if i == 2:
                # Task energy is an aim. It says nothing about matched system power.
                target("active/2/task-power", t["taskEnergyMJ"]/1000/t["elapsedS"] <= .25)
            if i == 0:
                target("active/0/delivery", r["publicationToDecodeMs"]["p95"] <= 10)
        print(n, "watchers, total hints", sum(r["offeredHints"] for r in group),
              "max CPU %", max(r["observer"]["withExitedChildrenPct"] for r in group),
              "max trial p95 ms", max(r["publicationToDecodeMs"]["p95"] for r in group))


def mixed(data):
    assert Counter((r["level"],r["trial"],r["readHz"]) for r in data) == Counter(
        (i,k,hz) for i in range(3) for k in range(3) for hz in (2,50))
    for r in data:
        i, hz = r["level"], r["readHz"]
        label = f"mixed/{i}/{hz}Hz"
        assert r["case"] == "mixed" and r["receivedHints"] == r["offeredHints"] == 1000*10**i
        assert r["watches"] == TIERS[i] and r["staleDuringPause"]
        assert r["limitsAtStart"] == dict(watches=TIERS[i]+1, leases=3)
        assert r["totals"]["cancelled"] == r["totals"]["undelivered"] == 1
        assert r["slowReads"] == r["maxInFlight"] == r["cancelled"] == r["timedOutClients"] == 1
        assert not r["healthyGaps"] and not r["sourceGaps"]
        target(label+"/stall", r["cachedMs"] < 250)
        target(label+"/cpu", r["observer"]["withExitedChildrenPct"] <= (2,6,15)[i])
        if not i:
            target(label+"/delivery", r["healthyDeliveryMs"]["p95"] <= 10)
        assert set(r["reads"]) == {"snapshot","status","health"}
        for name, record in r["reads"].items():
            assert record["offered"] == record["completed"] == hz*10
            assert record["rejected"] == record["failed"] == 0
            assert all(d["n"] == hz*10 for d in record["successMs"].values())
            response(label+"/"+name, i, record["successMs"])
    print(len(data), "mixed trials, intentional cancellations", sum(r["cancelled"] for r in data),
          "slowest stalled probe ms", max(r["cachedMs"] for r in data))


def graphics(data):
    assert Counter(r["case"] for r in data) == {
        "browser":4, "terminal":4, "terminalExit":4, "interfaces":1, "offscreen":8,
        "semantics":3, "syntheticOnly":1}
    for r in data:
        if r["case"] == "offscreen":
            assert r["overlapMs"] > 0 and 2*len(r["results"]) == 2*r["pairs"] == r["tasksExited"]
            for lane, x in enumerate(r["results"]):
                assert x["changed"] == x["set"] == x["readBack"] == x["verifiedReceipts"] == 32
                assert x["gpuTimestamps"] == 33 and x["pixelErrors"] == x["childExit"] == 0
                assert x["focusChanges"] == x["pointerChanges"] == x["activations"] == 0
                # A teardown pointer difference is reported, never silently qualified as no interference.
                if x["teardownPointerChanged"]:
                    print("Indeterminate pointer displacement during teardown, trial", r["trial"], "controller", lane)
        elif r["case"] == "terminal":
            assert r["unchangedReference"] == r["readBackAndGrid"] == r["writes"] == 24
            assert r["attachedClients"] == 0
        elif r["case"] == "terminalExit":
            assert r["serverExited"] and r["panesRetired"] == 2 and r["socketRemoved"]
        elif r["case"] == "browser":
            assert r["verified"] == r["updates"] == r["referenceUnchanged"] == 32
        elif r["case"] == "semantics":
            assert r["buttonVerified"] == r["checkVerified"] == 8 and r["childExited"] == 1
            assert r["drawingFound"] == 1 and r["drawingPress"] == r["drawingVerified"] == 0
    assert one(data,"syntheticOnly")["realAllocations"] == 0
    assert one(data,"interfaces")["virtualFamilies"] == 4


def validate_stages(r):
    n = r["completed"]
    p = r["paired"]
    assert p["residualMs"]["n"] == n
    assert 0 <= p["authAtLeastMs"] <= p["admissionAtLeastMs"] <= n
    assert 0 <= p["authMajorityOnMiss"] <= p["admissionAtLeastMs"]
    assert 0 <= p["queueAtLeastMs"] <= p["admissionAtLeastMs"] and 0 <= p["elapsedAtLeast50Ms"] <= n
    if r["reuse"]:
        assert p["authAtLeastMs"] == p["authMajorityOnMiss"] == 0
        assert p["residualMs"] == r["successMs"]["admit"]


def recheck(data):
    assert len(data) == 12
    assert Counter((r["level"],r["reuse"],r["trial"]) for r in data) == Counter(
        (level,reuse,i) for level in (0,1) for reuse in (False,True) for i in range(3))
    for r in data:
        assert r["action"] == "capabilities" and r["paced"] and r["clients"] == TIERS[r["level"]]
        assert r["offered"] == r["completed"] >= 1000 and not r["failed"] and not r["rejected"]
        assert not r["allOps"]["undelivered"]
        validate_stages(r)
        mode = "reuse" if r["reuse"] else "connect"
        response(f'recheck/{r["level"]}/{mode}', r["level"], r["successMs"])


CHECK = {"isolated":isolated, "active":active, "mixed":mixed, "graphics":graphics,
         "live":live, "recheck":recheck}


def negative_checks():
    final = dict(offered=2, admitted=1, rejected=1, completed=1, cancelled=0, unresolved=0,
                 peak=1, peakQueued=1, terminal=0, undelivered=0)
    audit({"totals":final})
    for bad in ({"title":"private"}, {"case":"/private/path"}, {"totals":dict(final, unresolved=1)},
                {"totals":dict(final, completed=2, cancelled=-1)}, {"allOps":dict(final, admitted=0)}, {"p50":9,"max":1,"n":50}, {"highBytes":16*1024**2+1}):
        try:
            audit(bad)
        except AssertionError:
            continue
        raise ValueError("invalid negative control passed")


def main():
    if not __debug__:
        raise RuntimeError("qualification requires assertions")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", choices=SUITES)
    parser.add_argument("--folder", type=Path, help="read aggregate run files from this directory instead of the archive")
    parser.add_argument("--require-targets", action="store_true")
    args = parser.parse_args()
    negative_checks()
    if not args.folder:
        manifest = json.loads((ARCHIVE/"manifest.json").read_text())
        assert manifest["source"] == "fef346f3c559e20a0861a00f7075f8c4c14305f9"
        assert set(manifest["scope"]) == set((*SUITES, "exploratory"))
        assert set(manifest["binarySHA256"]) == {"halcyon","halcyon-check"}
        assert all(re.fullmatch(r"[0-9a-f]{64}",d) for d in manifest["binarySHA256"].values())
        assert set(manifest["sha256"]) == {s+".jsonl" for s in (*SUITES, "exploratory")}
        prior = rows(ARCHIVE/"exploratory.jsonl")
        assert len(prior) == 32
        for sample in prior:
            audit(sample)
            if "offered" in sample:
                assert sample["offered"] == sample["completed"] + sample["rejected"] + sample["failed"]
        for name, expected in manifest["sha256"].items():
            assert hashlib.sha256((ARCHIVE/name).read_bytes()).hexdigest() == expected, name
    for suite in [args.suite] if args.suite else SUITES:
        data = list(raw(args.folder, suite)) if args.folder else rows(ARCHIVE/(suite+".jsonl"))
        for r in data:
            audit(r)
        CHECK[suite](data)
        print(suite, "aggregate invariants checked", len(data))
    if MISSES:
        print("MEASURED TARGET MISSES (trial counts)", dict(sorted(MISSES.items())))
        if args.require_targets:
            raise SystemExit(2)
    print("Aggregation only. No hardware, acceptance or promotion inferred.")


if __name__ == "__main__":
    main()
