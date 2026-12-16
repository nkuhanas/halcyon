"""Verify archived resident observations and switch benchmarks without touching the live WM."""
from hashlib import sha256
import json
import math
from pathlib import Path
import re

from bar_performance import MEMORY, MIB, PEAK, RATES, check, require
from wm_performance import series, switches


ROOT = Path(__file__).resolve().parents[1] / "docs/performance/wm/resident"
COST_FILES = ("initial.jsonl",)
RECORDS = ("sources.json", "return.json", "switches.json")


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


def main():
    entries = set(RECORDS + COST_FILES)
    sums = (ROOT / "SHA256SUMS").read_text().splitlines()
    require({p.name for p in ROOT.glob("*.json*")} == entries, "untracked or missing result")
    expected = {f"{sha256((ROOT/name).read_bytes()).hexdigest()}  {name}" for name in entries}
    require(len(sums) == len(entries) and set(sums) == expected, "resident result checksum")
    sources = json.loads((ROOT / "sources.json").read_text())
    for key in ("first", "updated", "dotfiles", "sampler"):
        require(re.fullmatch(r"[a-f0-9]{40}", sources[key]), "missing source")
    for key in ("firstHashes", "updatedHashes"):
        require(set(sources[key]) == {"source", "installed"} and
                all(re.fullmatch(r"[a-f0-9]{64}", v) for v in sources[key].values()), "unidentified build")
    require(re.fullmatch(r"[a-f0-9]{64}", sources["loginBar"]), "missing bar build")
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
    for miss in misses:
        print("NUMERICAL MISS ·", miss)
    print("PASS · resident archive integrity only, includes the interrupted session and verified recovery")


if __name__ == "__main__":
    main()
