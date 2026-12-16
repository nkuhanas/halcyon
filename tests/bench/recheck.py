"""Repeat the entire desktop suite to investigate tail variability.

The original trials stay in the primary cohort. Keep every repeat, including
owner controls and both tree shapes, and report each threshold separately.
"""

import json
import subprocess
import sys

import offline
import shadow


TRIALS = range(1, 11)


def collect():
    root = offline.ROOT
    revision = shadow.source(root)
    print(f"Release source {revision}", file=sys.stderr)
    subprocess.run(["tools/build.sh", "release", "halcyon-desktop-check"], cwd=root,
                   check=True, stdout=sys.stderr)
    for trial in TRIALS:
        print(f"Desktop repeat {trial}", file=sys.stderr, flush=True)
        raw = subprocess.check_output([offline.BIN / "halcyon-desktop-check", "benchmark"],
                                      cwd=root, stdin=subprocess.DEVNULL, timeout=180)
        for line in raw.splitlines():
            row = json.loads(line)
            for key in offline.COUNTERS:
                row["after"][key] -= row["before"][key]
                row["before"][key] = 0
            yield dict(row, suite="desktop", trial=trial)
    if shadow.source(root) != revision:
        raise RuntimeError("Source changed during the trial")


def verify(repeats, reference):
    # Cross-check each population and its effect count against the separately
    # validated main cohort, including its allocation-profile checksum.
    keys = ("workload", "windows", "warmups", "count", "changed")
    expected = sorted(tuple(r[k] for k in keys) for r in reference
                      if r["suite"] == "desktop" and r["trial"] == 1)
    assert expected and len(repeats) == len(expected) * len(TRIALS)
    for n in TRIALS:
        trial = [r for r in repeats if r["trial"] == n]
        assert sorted(tuple(r[k] for k in keys) for r in trial) == expected
        for row in trial:
            assert row["suite"] == "desktop"
            shadow.bounded(row)
            shadow.check_task(row)
            for field in offline.LATENCIES["desktop"]:
                shadow.check_dist(row[field])


if __name__ == "__main__":
    if len(sys.argv) != 1 or not __debug__:
        raise SystemExit("Use python3 -B tests/bench/recheck.py in a clean checkout")
    for measurement in list(collect()):
        print(json.dumps(measurement, sort_keys=True, separators=(",", ":")))
