"""Opt in with --live. Only aggregate results may leave the private test directory."""
import argparse
import contextlib
import json
import os
from pathlib import Path
import select
import signal
import subprocess as sub
import time

from meter import children, delta, fds, gone, memory, quantiles, sample, stamp, tree, usage

if not __debug__:
    raise RuntimeError("Qualification requires assertions. Do not pass -O.")

ROOT = Path(__file__).resolve().parents[2]
BINARY = ROOT / ".build/release/halcyon"


def emit(name, **data):
    print(json.dumps({"case": name, **data}, sort_keys=True), flush=True)


def query(binary, *args, ok=True):
    p = sub.run([binary, *args, "--json"], capture_output=True, timeout=6, stdin=sub.DEVNULL)
    if (p.returncode == 0) != ok:
        raise AssertionError(f"{args[0]} unexpected exit {p.returncode}")
    return json.loads(p.stdout)


def accountable(q, final=False):
    assert q["offered"] == q["admitted"] + q["rejected"]
    assert q["admitted"] == q["completed"] + q["cancelled"] + q["unresolved"]
    if final:
        assert q["unresolved"] == q["terminal"] == 0


@contextlib.contextmanager
def session(binary, *, command=None, stop=signal.SIGTERM, case="shutdown"):
    p = sub.Popen(command or [binary, "observe", "--json"], stdin=sub.DEVNULL, stdout=sub.PIPE,
                  stderr=sub.PIPE)
    owned = {}
    try:
        assert select.select([p.stdout], [], [], 3)[0], "observer startup timeout"
        ready = json.loads(p.stdout.readline())
        assert ready.get("session") == "ready", "no exclusive observer"
        yield p
    finally:
        if p.poll() is None:
            for pid in tree(p.pid):
                try:
                    owned[pid] = stamp(pid)
                except ProcessLookupError:
                    continue
            p.send_signal(stop)
        try:
            body, _ = p.communicate(timeout=4)
        except sub.TimeoutExpired:
            p.kill()
            p.wait(timeout=3)
            raise
        gone(owned)
        if stop == signal.SIGKILL:
            assert p.returncode == -signal.SIGKILL
            emit(case, forced=True, exited=len(owned))
        else:
            assert p.returncode == 0
            h = json.loads(body)["health"]
            accountable(h["operations"], True)
            assert h["bufferedBytes"] == h["watches"] == h["connections"] == 0
            emit(case, exited=len(owned), totals=h["operations"], refused=h["refusedConnections"],
                 high=h["peakConnections"], highBytes=h["peakBytes"], rejectedPeers=h["rejectedPeers"],
                 hints=h["hints"], refreshes=h["refreshes"], slow=h["slowReads"],
                 clientGaps=h["clientGaps"], sourceGaps=h["sourceGaps"])


def ready(r):
    return (r.get("origin") == "cached" and r.get("backendVersion") == "0.22.1-Beta"
            and "topology" in r.get("coverage", {}).get("verifiedFacets", [])
            and r.get("health", {}).get("link") == "hintsOnly"
            and not r["coverage"]["completeMembership"])


def ready_source(binary):
    end = time.monotonic() + 3
    while time.monotonic() < end:
        r = query(binary, "health")
        if ready(r):
            return r
        time.sleep(0.1)
    raise AssertionError("no passive source with verified topology")


def vendor():
    r = sub.run(["/usr/bin/pgrep", "-x", "AeroSpace"], capture_output=True, timeout=3)
    matches = r.stdout.splitlines()
    return [int(matches[0])] if len(matches) == 1 else []


def idle(binary, seconds, runs):
    # Settle the cold reader and code caches. No CLI queries or process sampling in each window.
    with session(binary) as p:
        ready_source(binary)
        time.sleep(5)
        for run in range(runs):
            h0 = query(binary, "health")["health"]
            cohort = tree(p.pid)
            assert len(cohort) == 3, "observer, worker and subscription required"
            wm = vendor()
            baseline = sample(wm)
            descriptors = [fds(pid) for pid in cohort]
            before = sample(cohort)
            start = time.monotonic()
            wall = time.time()
            time.sleep(seconds)
            elapsed = time.monotonic() - start
            wall_delta = time.time() - wall
            after = sample(cohort)
            end = sample(wm)
            assert cohort == tree(p.pid), "unstable observation tree"
            h = query(binary, "health")["health"]
            assert h["link"] == "hintsOnly"
            emit("idle", run=run, wallS=round(wall_delta, 4), tree=delta(before, after, elapsed),
                 vendor=delta(baseline, end, elapsed) if wm else None,
                 perTask=[delta({i: before[i]}, {i: after[i]}, elapsed) for i in cohort],
                 fds=descriptors, hints=h["hints"] - h0["hints"],
                 reads=h["refreshes"] - h0["refreshes"], sourceGaps=h["sourceGaps"] - h0["sourceGaps"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--live", action="store_true", required=True)
    parser.add_argument("--binary", type=Path, default=BINARY)
    parser.add_argument("--seconds", type=int, default=600)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("case", choices=["idle"])
    a = parser.parse_args()
    assert 1 <= a.seconds <= 3600 and 1 <= a.runs <= 10
    capabilities = query(a.binary, "capabilities")
    assert capabilities["origin"] == "local" and capabilities["catalog"]["observation"] == "passive only"
    idle(a.binary, a.seconds, a.runs)
