"""R1 corrective regressions. Only qualification workers and private socket namespaces."""
import argparse
import json
import subprocess
from collections import Counter

from isolated import CHECK, Lab
from meter import quantiles
from production import rail_spaces, watcher_spaces


def parity_reference():
    # Exercise the live bracket's independent join using only made-up rows.
    def rows(first):
        return "".join(f"{i}\t{first if i <= 10 else 1}\tfalse\tfalse\n" for i in range(1, 21))

    displays = {1: (False,), 2: (True,)}
    for ids, order, first in [
        (displays, [2, 1], 2), ({99: (True,)}, [99], 1),
        ({4: (False,), 57: (True,), 41: (False,)}, [57, 41, 4], 3),
    ]:
        spaces = rail_spaces(rows(first), ids, order)
        assert spaces["9"][0] == order[-1] and spaces["20"][0] == order[0]
    for order, first in [([2, 1], 0), ([2, 1], 3), ([1, 2], 1), ([2, 2], 1), ([2], 1), ([2, 9], 1)]:
        try:
            rail_spaces(rows(first), displays, order)
        except AssertionError:
            continue
        raise AssertionError("reference accepted an ambiguous screen")
    rail = ("rail-v1\t100\n9\t1\ttrue\ttrue\t15\t150\n"
            "12\t2\tfalse\tfalse\t16\t160\n9\t1\ttrue\ttrue\t18\t180\n")
    displays = {91: (True, True), 4: (False, False)}
    for hint in [None, "99\t14", "101\t14"]:
        spaces, counts = watcher_spaces(rail, hint, displays, [91, 4], {15:150, 16:160, 18:888})
        assert counts == {"9":1, "12":1} and len(spaces) == 20
        assert spaces["9"] == (91, True, hint != "101\t14")
        assert spaces["14"] == ((4, True, True) if hint == "101\t14" else (4, None, False))
    print("PASS · independent display order, unknown visibility, focus ordering and PID reuse", flush=True)


def report_loss():
    with Lab() as lab:
        lab.send("9")
        seed = lab.query("snapshot", "--fresh")
        assert seed["workspaces"][8]["reportedOccupied"] == 2
        assert len(seed["reportedWindows"]) == 1 and not seed["coverage"]["completeMembership"]
        lab.send("?.")
        hint = lab.wait(lambda r: r["health"]["hints"] == 1)
        assert hint["quality"] == "stale" and not hint["refreshing"]
        missing = lab.query("snapshot", "--fresh")
        assert missing["sampledNs"] - seed["sampledNs"] < 5_000_000_000
        for reply in (missing, lab.query("snapshot"), lab.query("status", "--bank", "1")):
            assert reply["revision"] == missing["revision"]
            assert reply["coverage"]["windowUniverse"] == "unavailable"
            assert not reply["coverage"]["completeMembership"]
            assert "windows" not in reply and "reportedWindows" not in reply
            assert all("occupied" not in r and "reportedOccupied" not in r for r in reply["workspaces"])
            state = next(s for s in reply["fieldStates"] if s["field"] == "membership")
            assert state["quality"] == "partial" and state["reason"] == "incompleteInventory"
            assert not ({"reportRevision", "reportSource", "ageNs", "sampledAt"} & state.keys())
        text = subprocess.check_output(lab.command("snapshot"), text=True, timeout=4)
        row, = [line for line in text.splitlines() if line.startswith("owner.9 ")]
        assert row.rstrip().endswith("?") and "occupancy unknown" in text
        journal = lab.query("explain")["journal"]
        assert journal[-2]["change"] == "hinted" and journal[-1]["change"] == "degraded"
        assert journal[-1]["reason"] == "incompleteInventory"
        assert journal[-1]["revision"] == missing["revision"]
        assert lab.query("health")["health"]["lastFailure"] == "incompleteInventory"
        lab.send("1")
        new = lab.query("snapshot", "--fresh")
        assert new["workspaces"][8]["reportedOccupied"] == 1
        assert not new["coverage"]["completeMembership"]
    print("PASS · shared --fresh, cached JSON/text and journal, owner.9 ~2 → ? → ~1", flush=True)


def watchdog(retry, count):
    name = "watchdog-retry" if retry else "watchdog-stop"
    totals = Counter()
    samples = []
    reaped = 0
    for _ in range(count):
        run = subprocess.run([CHECK, name], stdout=subprocess.PIPE, timeout=15)
        if run.returncode:
            # The fixture summary contains only counters and relative times.
            # Preserve it alongside the exact failed teardown assertion.
            print(run.stdout.decode(errors="replace"), flush=True)
            run.check_returncode()
        row = json.loads(run.stdout)
        assert row["retry"] == retry and row["peak"] == 1 and not row["lateAccepted"]
        assert row["lateBuffered"] == retry and row["opened"] == row["reapedGroups"] == 1 + retry
        reaped += row["reapedGroups"]
        totals.update({k: row["totals"][k] for k in (
            "offered", "admitted", "rejected", "completed", "cancelled", "unresolved", "terminal")})
        t = row["relativeNs"]
        assert 0 < t["before"] < t["retiring"] <= t["cached"] < t["answered"] < t["cancelled"] < t["reaped"]
        if retry:
            assert t["drain"] <= t["drainingRead"] < t["drainingAnswer"] < t["reaped"]
            assert t["replacement"] >= t["reaped"] > t["retiring"] + 480_000_000
        else:
            assert t["cancelled"] <= t["stop"] < t["closed"] < t["reaped"]
        samples.append(t)
    assert totals["unresolved"] == totals["terminal"] == totals["rejected"] == 0
    assert totals["admitted"] == totals["completed"] + totals["cancelled"] == totals["offered"]
    metrics = {
        "cache": ("cached", "answered"), "throughCancellation": ("retiring", "cancelled"),
        "cleanup": ("retiring", "reaped"), "nativeDrain": ("drain", "reaped"),
        **({"afterReapToRetry": ("reaped", "replacement"), "duringDrain": ("drainingRead", "drainingAnswer")}
           if retry else {"stopToEOF": ("stop", "closed")}),
    }
    ms = {k: quantiles([s[b] - s[a] for s in samples], 1e6) for k, (a, b) in metrics.items()}
    print(json.dumps(dict(case=name, reapedGroups=reaped, totals=totals, ms=ms)), flush=True)
    assert ms["cache"]["max"] < 250


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("qualification requires assertions")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trials", type=int, default=1)
    args = parser.parse_args()
    if not 1 <= args.trials <= 100:
        parser.error("expected 1 through 100 trials per watchdog case")
    subprocess.run([CHECK, "core"], check=True, timeout=30)
    subprocess.run([CHECK, "finite-worker"], check=True, timeout=10)
    parity_reference()
    report_loss()
    for extended in (False, True):
        watchdog(extended, args.trials)
