"""Verify archived resident observations and switch benchmarks without touching the live WM."""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import re
import subprocess
import sys

from bar_performance import MEMORY, MIB, PEAK, RATES, check, require
from wm_performance import BYTES as SESSION_BYTES, RATES as SESSION_RATES, positive, series, switches


ROOT = Path(__file__).resolve().parents[1] / "docs/performance/wm/resident"
COST_FILES = ("initial.jsonl",)
RECORDS = ("sources.json", "return.json", "switches.json", "timeout.json", "unsettled.json",
           "settlement-switches.json", "signed-failure.json", "fit-switches.json", "order-float.json",
           "order-switches.json", "unconfirmed-close.json")


def costs(path):
    rows = [json.loads(line) for line in path.read_text().splitlines()]
    require(len(rows) == 2, "expected two minute-long observations")
    for index, row in enumerate(rows, 1):
        require(set(row) == {"components", "native", "predecessor", "combined"}, "cohort fields")
        members = row["components"]
        groups = {"native": ("bar", "wm"), "predecessor": ("modeStreams", "standby", "watcher")}
        require(set(members) == set(groups["native"] + groups["predecessor"]), "missing process group")
        totals = {key: row[key] for key in ("native", "predecessor", "combined")}
        for component in (*totals.values(), *members.values()):
            check(component)
            require(component["elapsedSeconds"] == totals["combined"]["elapsedSeconds"], "split interval")
        for key, parts in [*groups.items(), ("combined", tuple(members))]:
            total = totals[key]
            for rate in RATES:
                summed = sum(members[part][rate] for part in parts)
                require(math.isclose(total[rate], summed, abs_tol=1e-8), "unmatched task rates")
            for metric in MEMORY:
                # Quantiles on a time-aligned sum, never a sum of medians.
                for rank in PEAK:
                    require(total[metric][rank] >= max(members[p][metric][rank] for p in parts), "invalid total")
                require(total[metric]["max"] <= sum(members[p][metric]["max"] for p in parts), "invalid peak")
        for key in ("wm", "native", "predecessor", "combined"):
            sample = members[key] if key in members else totals[key]
            print(f"{path.stem} minute {index} · {key} · {sample[RATES[0]]:.3f}% CPU + "
                  f"{sample[RATES[1]]:.3f}% reaped · {sample[MEMORY[0]]['p50']/MIB:.2f} MiB median physical")


def checked_session(name, cause, outcomes, recovery):
    row = json.loads((ROOT / name).read_text())
    require(row["endedBy"] == "failure" and row["failure"] == cause, "missing interrupted session")
    nav = row["navigation"]
    require(tuple(nav[x] for x in ("received", "verified", "superseded", "withheld")) == outcomes,
            "wrong observed navigation counts")
    require(nav["received"] == sum(nav[k] for k in ("verified", "superseded", "withheld", "coalesced")),
            "unsettled navigation accounting")
    require(row["input"]["count"] == nav["verified"], "unexpected mixed actions in these sessions")
    cleanup = row["cleanup"]
    require((cleanup["verified"], cleanup["targets"]) == recovery, "changed recovery coverage")
    require((cleanup["verified"] < cleanup["targets"]) == ("firstIssue" in cleanup), "missing recovery failure")
    for group in ("input", "hover", "tiling"):
        for field, item in row.get(group, {}).items():
            if field.endswith("NS"):
                series(item, ("median", "p95", "max"))
    samples = row["lastCosts"]
    require([x["name"] for x in samples] == ["guard-and-writer", "suspended-incumbent", "compatibility-streams"],
            "unexpected resident sample")
    require(len({x["elapsedMS"] for x in samples}) == 1, "unaligned session intervals")
    for item in samples:
        require(item["samples"] > 1 and item["elapsedMS"] > 0 and item["processes"] > 0, "empty cost interval")
        for metric in SESSION_RATES:
            require(math.isfinite(item[metric]) and item[metric] >= 0, "invalid rate")
        for metric in SESSION_BYTES:
            series(item[metric], ("median", "p95", "max"))
    print(f"RECORDED · {cause} · {nav['verified']}/{nav['received']} verified selections · "
          f"{cleanup['verified']}/{cleanup['targets']} verified returns")
    return row


def floating(rows, label, archived=False):
    # The archived run counted each raise. A repair is now one step.
    require(len(rows) == 3, "missing stacking workload")
    for n, row in zip((1, 3, 8), rows):
        require(row["floats"] == n and row["tiles"] == 2 and row["pairs"] == 2_000 and row["warmup"] == 20,
                "wrong floating order workload")
        require(row["submitted"] == row["verified"] == (n if archived else 1) * row["pairs"] and row["unconfirmed"] == 0,
                "unsettled order repairs")
        require(all(positive(row[name]) for name in ("cpuNS", "residentBytes", "footprintBytes")), "task data")
        ordered, repair = [series(row[key], ("p50", "p95", "p99", "max")) for key in ("orderedNS", "repairNS")]
        print(f"{label} · {n} floating · ordered / synthetic restack p95 {ordered[1]/1000:.3f} / "
              f"{repair[1]/1000:.3f} µs")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--measure", action="store_true", help="also replay release floating-order decisions")
    args = parser.parse_args()
    entries = set(RECORDS + COST_FILES)
    sums = (ROOT / "SHA256SUMS").read_text().splitlines()
    require({p.name for p in ROOT.glob("*.json*")} == entries, "untracked or missing result")
    expected = {f"{sha256((ROOT/name).read_bytes()).hexdigest()}  {name}" for name in entries}
    require(len(sums) == len(entries) and set(sums) == expected, "resident result checksum")
    sources = json.loads((ROOT / "sources.json").read_text())
    for key in ("first", "updated", "dotfiles", "sampler", "settlement", "singleBankBar",
                "sourceBar", "signed", "fit", "samplerV2", "floatTransfer", "floatBench", "floatLogin"):
        require(re.fullmatch(r"[a-f0-9]{40}", sources[key]), "missing source")
    for key in ("firstHashes", "updatedHashes", "settlementHashes", "signedInitialHashes", "signedHashes", "floatLoginHashes"):
        require(set(sources[key]) == {"source", "installed"} and
                all(re.fullmatch(r"[a-f0-9]{64}", v) for v in sources[key].values()), "unidentified build")
    require(re.fullmatch(r"[a-f0-9]{64}", sources["loginBar"]), "missing bar build")
    require(re.fullmatch(r"[a-f0-9]{64}", sources["singleBankBarHash"]), "missing folded bar build")
    require(re.fullmatch(r"[a-f0-9]{64}", sources["sourceBarHash"]), "missing source-indicator bar build")
    require(sources["settlementHashes"]["source"] == sources["signedInitialHashes"]["source"]
            and sources["settlementHashes"]["installed"] != sources["signedInitialHashes"]["installed"],
            "signing transition must preserve the original input binary")
    closed = checked_session("unconfirmed-close.json", "unconfirmedClose", (12, 12, 0, 0), (7, 7))
    require(not closed["interrupted"] and closed["displayCount"] == 1 and closed["matchedWindows"] == 7,
            "changed late close baseline")
    failed_split = checked_session("signed-failure.json", "sizeMismatch", (77, 64, 12, 0), (9, 9))
    launches = failed_split["launches"]
    require(failed_split["interrupted"] and failed_split["displayCount"] == 1
            and failed_split["matchedWindows"] == 8 and failed_split["navigation"]["coalesced"] == 1
            and failed_split["navigation"]["deferred"] == 83, "incomplete signed run accounting")
    require(launches["input"]["received"] == 30 and launches["requested"] == launches["started"] == 13
            and launches["placed"] == 12 and launches["awaiting"] == "placement"
            and failed_split["visibleSplits"] == failed_split["tiling"]["splits"] == 7,
            "launch receipts must distinguish request, dispatch, placement and split")
    timeout = checked_session("timeout.json", "writeTimeout", (5, 2, 2, 1), (8, 8))
    require(timeout["interrupted"] and timeout["launches"]["requested"] == 0, "timeout classification")
    pending = checked_session("unsettled.json", "unsettledWindow", (66, 51, 3, 12), (8, 10))
    require(pending["cleanup"]["firstIssue"] == "identity" and pending["navigation"]["deferred"] == 84
            and pending["recovery"]["restored"] == 11 and pending["recovery"]["lastIssue"] == "sizeMismatch",
            "lost withdrawal or geometry evidence")
    for name in COST_FILES:
        costs(ROOT / name)
    failed = json.loads((ROOT / "return.json").read_text())
    require(failed["endedBy"] == "failure" and failed["failure"] == "frameMismatch" and failed["interrupted"],
            "lost an unsuccessful resident run")
    require(failed["cleanup"]["verified"] == failed["cleanup"]["targets"] == 12, "unverified return")
    require(failed["launches"]["placed"] == 7 and failed["launches"]["requested"] == 8
            and failed["launches"]["awaiting"] == "placement", "launch accounting")
    require(failed["input"]["count"] == 261, "owner sample")
    for group in ("input", "hover", "tiling"):
        for field, value in failed[group].items():
            if field.endswith("NS"):
                series(value, ("median", "p95", "max"))
    benchmarks = json.loads((ROOT / "switches.json").read_text())
    require(set(benchmarks) == {"first", "updated"}, "missing comparison")
    misses = []
    for key in ("first", "updated"):
        misses.extend(switches(benchmarks[key], key))
    misses.extend(switches(json.loads((ROOT / "settlement-switches.json").read_text()), "settlement"))
    replay = json.loads((ROOT / "fit-switches.json").read_text())
    require(set(replay) == {"signed", "fit"}, "missing fitted launch comparison")
    for key in ("signed", "fit"):
        misses.extend(switches(replay[key], key))
    misses.extend(switches(json.loads((ROOT / "order-switches.json").read_text()), "float transfer"))
    floating(json.loads((ROOT / "order-float.json").read_text()), "archived", archived=True)
    if args.measure:
        command = [sys.executable, "-B", Path(__file__).parent / "bench/wm.py", "--floating"]
        floating(json.loads(subprocess.check_output(command, stdin=subprocess.DEVNULL, timeout=30)), "repeat")
    for miss in misses:
        print("NUMERICAL MISS ·", miss)
    print("PASS · resident archive integrity only, including incomplete returns and interrupted sessions")


if __name__ == "__main__":
    main()
