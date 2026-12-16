"""Check aggregate-only cutover evidence. No access to the user's desktop."""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import re
from statistics import median
import sys

from bar_performance import MEMORY, MIB, PEAK, RATES, check, require
from wm_performance import series, switches


ROOT = Path(__file__).resolve().parents[1] / "docs/performance/wm/cutover"
FILES = ("costs", "layouts", "routes", "sources")


def fields(record, names):
    require(set(record) == set(names.split()), f"unexpected fields · expected {names}")


def counts(record, names):
    fields(record, names)
    require(all(type(n) is int and n >= 0 for n in record.values()), "invalid counter")


def revision(value):
    require(re.fullmatch("[a-f0-9]{40}", value), "missing revision")


def archive(root):
    raw = {name: (root / (name + ".json")).read_bytes() for name in FILES}
    lines = (root / "SHA256SUMS").read_text().splitlines()
    require(lines == [f"{sha256(data).hexdigest()}  {name}.json" for name, data in raw.items()],
            "cutover checksum mismatch")
    return [json.loads(raw[name]) for name in FILES]


def costs(rows, versions):
    require([row["version"] for row in rows] == versions, "missing release")
    for row in rows:
        fields(row, "wm bar displays version minutes")
        revision(row["wm"])
        revision(row["bar"])
        require(row["displays"] == (2 if row["version"] in ("docked", "utility", "reveal") else 1), "display count")
        require(len(row["minutes"]) == 2, "incomplete collection")
        for i, minute in enumerate(row["minutes"], 1):
            fields(minute, "combined components")
            full, parts = minute["combined"], minute["components"]
            fields(parts, "bar wm")
            for sample in (full, *parts.values()):
                check(sample)
                require(sample["elapsedSeconds"] == full["elapsedSeconds"], "unaligned observations")
            for key in RATES:
                require(math.isclose(full[key], sum(p[key] for p in parts.values()), abs_tol=1e-8),
                        "missing or duplicated cost")
            for metric in MEMORY:
                for rank in PEAK:
                    require(full[metric][rank] >= max(p[metric][rank] for p in parts.values()),
                            "invalid simultaneous total")
                require(full[metric]["max"] <= sum(p[metric]["max"] for p in parts.values()), "peak")
            print(f"{row['version']} {i} · WM {parts['wm'][MEMORY[0]]['p50']/MIB:.2f} MiB · "
                  f"combined {full[MEMORY[0]]['p50']/MIB:.2f} MiB median / {full[MEMORY[0]]['max']/MIB:.2f} peak · "
                  f"CPU {full[RATES[0]]:.3f}% + {full[RATES[1]]:.3f}% reaped · "
                  f"wakeups {full[RATES[2]]:.2f} interrupt / {full[RATES[3]]:.2f} package idle per second")


def layouts(rows, releases):
    require([r["wm"] for r in rows] == [c["wm"] for c in releases], "session revisions")
    for i, row in enumerate(rows):
        fields(row, "wm displays shortcuts navigation input tiling closes launches unmatched")
        require(row["shortcuts"] == 56 and row["displays"] == (1 if i < 2 else 2), "session geometry")
        nav = row["navigation"]
        counts(nav, "coalesced deferred received superseded verified withheld")
        require(nav["received"] == sum(nav[k] for k in ("coalesced", "superseded", "verified", "withheld")),
                "unsettled navigation")
        cost = row["input"]
        fields(cost, "count omitted withWrites queueNS submittedNS verifiedNS")
        require(0 < cost["withWrites"] <= cost["count"] and cost["omitted"] == 0, "layout sample")
        require(cost["count"] >= nav["verified"], "missing layout costs")
        for name in ("queueNS", "submittedNS", "verifiedNS"):
            series(cost[name], ("median", "p95", "max"))
        close = row["closes"]
        counts(close, "hidden noReply pending removed sent unresolved")
        require(close["sent"] == sum(close[k] for k in ("hidden", "pending", "removed", "unresolved"))
                and close["noReply"] <= close["sent"], "unsettled closes")
        launch = row["launches"]
        fields(launch, "input placed requested started withheld")
        keys = launch["input"]
        counts(keys, "received busy deferred displaced expired")
        require(launch["placed"] <= launch["started"] <= launch["requested"], "launch attribution")
        require(keys["received"] == sum(keys[k] for k in ("busy", "displaced", "expired"))
                + launch["requested"] + launch["withheld"], "unsettled launch input")
        tiling = row["tiling"]
        counters = "omitted removals retiredWindows splits".split()
        allowed = set("candidateToMatchNS candidateToSubmitNS candidateToVerifiedNS launchToCallbackNS "
                      "launchToCandidateNS matchToSubmitNS missingToReflowNS planNS receiptToLaunchNS "
                      "receiptToVerifiedNS submitToVerifiedNS".split())
        counts({k: tiling[k] for k in counters}, " ".join(counters))
        require(set(tiling).difference(counters) <= allowed, "unexpected tiling measurement")
        for k in allowed.intersection(tiling):
            series(tiling[k], ("median", "p95", "max"))
        print(f"{row['wm'][:7]} · {nav['verified']}/{nav['received']} verified selections · "
              f"{cost['count']} successful layouts, {cost['verifiedNS']['p95']/1e6:.3f} ms p95 · "
              f"{launch['placed']}/{keys['received']} launches placed, {keys['busy']} busy")


def comparison(record, pins):
    fields(record, "native legacy")
    fields(record["legacy"], "childrenCPUNS completed helperHashes iterations requests transactionNS warmup")
    require(record["legacy"]["helperHashes"] == pins, "changed historical helpers")
    for run in record["native"]:
        fields(run, "admitted completed cpuNS footprintBytes frameChanges iterations planningNS "
                    "requests residentBytes transactionNS warmup windows")
    return switches(record, "comparison")


def supplement(root, name):
    data = (root / f"{name}.json").read_bytes()
    require((root / f"{name}.sha256").read_text() == f"{sha256(data).hexdigest()}  {name}.json\n",
            f"{name} checksum mismatch")
    return json.loads(data)


def utility(root):
    # The active geometry session and the later signed update have
    # different source revisions. Never pool their measurements.
    row = supplement(root, "utility")
    fields(row, "settlement release native")
    live = row["settlement"]
    fields(live, "wm displays shortcuts rebinds selectionsVerified selectionsReceived closesSent closesConfirmed input")
    revision(live["wm"])
    require(live["wm"] != row["release"]["wm"] and live["displays"] == 2 and live["shortcuts"] == 56,
            "unexpected utility session")
    require(live["selectionsReceived"] == live["selectionsVerified"] == 20
            and live["closesSent"] == live["closesConfirmed"] == 2 and live["rebinds"] == 0,
            "unsettled utility session")
    measurements = live["input"]
    fields(measurements, "count withWrites omitted queueNS submittedNS verifiedNS")
    require(measurements["count"] == measurements["withWrites"] == 22 and measurements["omitted"] == 0,
            "incomplete utility session")
    for metric in ("queueNS", "submittedNS", "verifiedNS"):
        series(measurements[metric], ("median", "p95", "max"))
    costs([row["release"]], ["utility"])
    for run in row["native"]:
        fields(run, "admitted completed cpuNS footprintBytes frameChanges iterations planningNS "
                    "requests residentBytes transactionNS warmup windows")
    return switches(row, "utility")


def verify(root):
    releases, observed, paired, meta = archive(root)
    costs(releases, ["early", "standalone", "profile", "docked"])
    layouts(observed, releases)
    fields(meta, "machine date toolchain dotfiles maintenance monitor installedWM compareInterruption")
    fields(meta["installedWM"], "source installed")
    for key in ("maintenance", "dotfiles"):
        revision(meta[key])
    for digest in meta["installedWM"].values():
        require(re.fullmatch("[a-f0-9]{64}", digest), "missing build identity")
    note = meta["monitor"]
    fields(note, "fault freshGuard patch stableChecks profiledSelections")
    counts(note["profiledSelections"], "received verified coalesced superseded withheld")
    require(not any(note["profiledSelections"].values()), "docked CPU sample included navigation")
    a, b, c = (note[k] for k in ("fault", "freshGuard", "patch"))
    for state in (a, b, c):
        fields(state, "phase registered failure rechecks screens matchedMisses verified bankCheck")
    require(a["phase"] == "waiting" and a["registered"] == 0 and a["failure"] == "topology"
            and a["rechecks"] >= 3 and a["screens"] == 1, "missing hotplug failure")
    for state in (b, c):
        require(state["phase"] == "active" and state["registered"] == 56 and state["screens"] == 2
                and state["failure"] is None and state["bankCheck"] and state["matchedMisses"] == 1,
                "inconsistent display recovery")
    require(note["stableChecks"] == 50 and c["verified"] == observed[-1]["navigation"]["verified"],
            "display observations")
    require([r["wm"] for r in paired] == [releases[i]["wm"] for i in (0, 2, 3)], "paired revisions")
    pins = json.loads((root.parent / "workspace.json").read_bytes())["legacy"]["helperHashes"]
    interruption = meta["compareInterruption"]
    fields(interruption, "revision timeoutSeconds phase completedBeforeInterruption completeRepeat")
    require(interruption["revision"] == releases[2]["wm"] and interruption["timeoutSeconds"] == 2
            and interruption["phase"] == "legacy warmup", "keep timeout separate")
    misses = comparison(interruption["completedBeforeInterruption"], pins)
    for row in paired:
        fields(row, "version wm runs")
        runs = row["runs"]
        require(len(runs) == 3, "missing repeat")
        for run in runs:
            misses += comparison(run, pins)
        for rank in ("p50", "p95"):
            old = median(r["legacy"]["transactionNS"][rank] for r in runs)
            new = median(r["native"][0]["transactionNS"][rank] for r in runs)
            print(f"{row['version']} median of {rank} · helper {old/1e6:.3f} ms · native {new/1e6:.6f} ms")
    misses += utility(root)
    costs([supplement(root, "reveal")], ["reveal"])
    print("PASS · cutover aggregates, source and terminal accounting. This verifier only read the archive.")
    return misses


if __name__ == "__main__":
    args = argparse.ArgumentParser()
    args.add_argument("--require-targets", action="store_true", help="gate only ordinary synthetic planning")
    strict = args.parse_args().require_targets
    failures = verify(ROOT)
    if failures:
        print("MEASURED TARGET MISSES · " + ", ".join(failures))
        if strict:
            sys.exit(2)
    else:
        print("PASS · ordinary synthetic plan p95 only. No end-to-end gate.")
