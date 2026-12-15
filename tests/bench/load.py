"""Native production session and clients with deterministic, isolated provider traffic."""
import argparse
import ctypes
from collections import Counter
import json
import math
from pathlib import Path
import select
import subprocess as sub
import time

from isolated import Lab, CHECK
from live import emit
from meter import delta, fds, lib, memory, quantiles, sample

lib.clock_gettime_nsec_np.restype = ctypes.c_uint64

TIERS = [(6, 100), (24, 1000), (100, 10000)]


def clients(lab, n, *args, mode):
    group = []
    for _ in range(n):
        c = sub.Popen(lab.command(*args, mode=mode), stdin=sub.PIPE, stdout=sub.PIPE, stderr=sub.PIPE)
        group.append(c)
        lab.children.append(c)
    return group


def expect(group, tag):
    for p in group:
        if not select.select([p.stdout], [], [], 5)[0] or p.stdout.readline().strip() != tag:
            reason = p.stderr.read(128).strip() if p.poll() is not None else b"no client exit"
            raise AssertionError(f"client did not return {tag!r} (exit {p.poll()}, {reason!r})")


def go(group):
    for c in group:
        c.stdin.write(b"go\n")
        c.stdin.flush()


def gather(group, timeout=15, *, allow_busy=False):
    results = []
    for c in group:
        out, err = c.communicate(timeout=timeout)
        if c.returncode != 0 and not (allow_busy and c.returncode == 1 and json.loads(out).get("error") == "busy"):
            raise AssertionError(f"client exit {c.returncode} {err[:60]}")
        results.append(json.loads(out))
    return results


def paired_stages(records, reuse):
    # These vectors contain completed samples only, in the same order per
    # client. Pair stages before computing percentiles. Reused requests have
    # already authenticated on their unmeasured first exchange.
    after = []
    exceeded = auth_slow = auth_majority = queue_slow = service_slow = 0
    for r in records:
        n = len(r["elapsed"])
        assert len(r["auth"]) == (0 if reuse else n)
        authentication = [0] * n if reuse else r["auth"]
        for admission, auth, queue, elapsed in zip(r["admit"], authentication, r["queued"],
                                                   r["elapsed"], strict=True):
            assert 0 <= auth and 0 <= queue <= admission - auth and admission <= elapsed
            after.append(admission-auth)
            if admission >= 1_000_000:
                exceeded += 1
                auth_slow += int(auth >= 1_000_000)
                auth_majority += int(2*auth >= admission)
                queue_slow += int(queue >= 1_000_000)
            service_slow += int(elapsed >= 50_000_000)
    return dict(admissionAtLeastMs=exceeded, authAtLeastMs=auth_slow, authMajorityOnMiss=auth_majority,
                queueAtLeastMs=queue_slow, elapsedAtLeast50Ms=service_slow,
                residualMs=quantiles(after,1e6))


def burst(binary, level, n, count, action, paced, reuse):
    with Lab(binary, level) as lab:
        if reuse:
            assert math.ceil(count/n) < 1024
        group = clients(lab, n, str(math.ceil(count/n)), action, mode="reuse" if reuse else "burst")
        expect(group, b"ready")
        before = sample([lab.pid])
        start = time.monotonic()
        if paced:
            initial = lib.clock_gettime_nsec_np(6) + 100_000_000  # CLOCK_MONOTONIC
            step = 1_000_000_000 // TIERS[level][1]
            for i, c in enumerate(group):
                c.stdin.write(f"go {initial+i*step} {n*step}\n".encode())
                c.stdin.flush()
        else:
            go(group)
        records = gather(group, timeout=90)
        elapsed = time.monotonic()-start
        task = delta(before, sample([lab.pid]), elapsed)
        metrics = {k: quantiles([t for r in records for t in r[k]], 1e6)
                   for k in ["elapsed", "auth", "queued", "admit", "projection", "scheduled", "late"]}
        errors = sum([Counter(r["errors"]) for r in records], Counter())
        offered = sum(r["attempts"] for r in records)
        rejected = sum(r["rejected"] for r in records)
        failed = sum(r["failed"] for r in records)
        completed = metrics["elapsed"]["n"]
        assert offered == completed + rejected + failed
        per_client = [len(r["elapsed"]) for r in records]
    emit("burst", level=level, clients=n, action=action, paced=paced, reuse=reuse, offered=offered, rejected=rejected,
         failed=failed, errors=dict(errors), completed=completed, successMs=metrics, observer=task,
         paired=paired_stages(records,reuse),
         servedClients=sum(c > 0 for c in per_client), minCompleted=min(per_client),
         maxCompleted=max(per_client), goodput=round(completed/elapsed, 1), allOps=lab.health["operations"],
         highBytes=lab.health["peakBytes"], refused=lab.health["refusedConnections"])
    assert not failed and not lab.health["operations"]["undelivered"]


def active(binary, level, seconds, run):
    n, rate = TIERS[level]
    # Same processes through a settled interval. The host time includes the fixture port,
    # batch ingress and client responses. The load generator and client cohort are separate.
    with Lab(binary, level) as lab:
        group = clients(lab, n, str(seconds+4), mode="tap")
        expect(group, b"ready")
        h0 = lab.query("health")["health"]
        assert h0["watches"] == n
        cohort = [p.pid for p in group]
        pulse = "." * (rate//100)
        # Warm the provider and projections. Never use command count as a hint count.
        lab.send(pulse)
        lab.wait(lambda r: r["health"]["hints"] >= len(pulse))
        time.sleep(.4)
        h0 = lab.query("health")["health"]
        before_clients = sample(cohort)
        before = sample([lab.pid])
        start = time.monotonic()
        late = []
        for i in range(seconds*100):
            deadline = start+i/100
            left = deadline-time.monotonic()
            if left > 0:
                time.sleep(left)
            late.append(time.monotonic()-deadline)
            lab.send(pulse)
        left = start+seconds-time.monotonic()
        if left > 0:
            time.sleep(left)
        elapsed = time.monotonic()-start
        # Freeze the cost interval first. Expose any backlog at the first post-window
        # sample and bound catch-up separately from the offered window.
        task = delta(before, sample([lab.pid]), elapsed)
        consumers = delta(before_clients, sample(cohort), elapsed)
        h = lab.query("health")["health"]
        outstanding = rate*seconds - (h["hints"] - h0["hints"])
        drain_ms = 0
        if outstanding:
            tail = time.monotonic()
            h = lab.wait(lambda r: r["health"]["hints"] >= h0["hints"] + rate*seconds,
                         timeout=.5)["health"]
            drain_ms = round((time.monotonic()-tail)*1000, 4)
        count = h["hints"]-h0["hints"]
        records = gather(group)
        changes = sum(r["changes"] for r in records)
        gaps = sum(r["gaps"] for r in records)
        latency = quantiles([v for r in records for v in r["publication"]], 1e6)
    emit("active", level=level, run=run, clients=n, offeredHints=rate*seconds, receivedHints=count,
         batches=100*seconds, lateMs=quantiles(late, .001), observer=task, consumers=consumers,
         backlogHints=outstanding, drainMs=drain_ms, seeds=sum(r["seeds"] for r in records),
         minChanges=min(r["changes"] for r in records), maxChanges=max(r["changes"] for r in records),
         setupRejections=h0["operations"]["rejected"],
         refreshes=h["refreshes"]-h0["refreshes"], coalesced=h["coalesced"]-h0["coalesced"],
         sourceGaps=lab.health["sourceGaps"], clientGaps=gaps, changes=changes,
         publicationToDecodeMs=latency, totals=lab.health["operations"], peakBytes=lab.health["peakBytes"])
    assert count == rate*seconds and h["watches"] == n and not lab.health["sourceGaps"]
    assert all(r["seeds"] == 1 and r["changes"] == len(r["publication"]) > 0 for r in records)
    assert 0 <= outstanding <= count and changes > 0 and lab.health["operations"]["rejected"] == h0["operations"]["rejected"]
    assert lab.health["operations"]["cancelled"] == 0 and not gaps


def churn(binary, n, cycles, settle):
    with Lab(binary) as lab:
        group = clients(lab, n, str(cycles+5), mode="churn")
        latency = []
        peak = 0
        for i in range(cycles+5):
            go(group)
            expect(group, b"seed")
            start = time.monotonic_ns()
            lab.send("!")
            expect(group, b"closed")
            if i >= 5:
                latency.append(time.monotonic_ns()-start)
            size = memory(sample([lab.pid]))["physMiB"]
            peak = max(peak, size)
            if i == 4:
                base = size
                baseline_fds = fds(lab.pid)
        for c in group:
            assert c.wait(timeout=4) == 0
        time.sleep(settle)
        final = memory(sample([lab.pid]))["physMiB"]
        end_fds = fds(lab.pid)
    h = lab.health
    emit("churn", clients=n, cycles=cycles, warmCycles=5, settled=settle,
         revoked=h["revocations"], base=base, final=final, peak=peak, growthMiB=round(final-base, 3),
         fdBase=baseline_fds, fdFinal=end_fds, gaps=h["clientGaps"], totals=h["operations"],
         releaseAllMs=quantiles(latency, 1e6))
    assert h["revocations"] == cycles+5
    assert h["operations"]["cancelled"] == n*(cycles+5)
    assert h["operations"]["offered"] == n*(cycles+5) + h["operations"]["rejected"] + lab.initial["health"]["operations"]["admitted"]
    assert h["clientGaps"] >= n*(cycles+5)
    assert end_fds <= baseline_fds and final-base <= max(4, .1*base)


def overload(binary, n):
    with Lab(binary) as lab:
        lab.send("s")
        # Occupy all 24 fresh reservations. More work must be rejected before it can enter.
        fresh = [lab.start("status", "--fresh", "--json") for _ in range(n)]
        held = lab.wait(lambda a: a["health"]["slowReads"] == 1)
        assert held["health"]["waitingReservations"] == min(n,24)
        cached = lab.query("status")
        assert cached["quality"] == "stale" and cached["clientNs"] < 250_000_000
        lab.send("u")
        results = gather(fresh, allow_busy=True)
        admitted = [r for r in results if not r.get("error")]
        denied = [r for r in results if r.get("error") == "busy"]
    emit("overload", population=n, admitted=len(admitted), busy=len(denied),
         cachedMs=cached["clientNs"]/1e6, allOps=lab.health["operations"], maxHeld=lab.health["operations"]["peak"])
    assert len(admitted) + len(denied) == n and len(admitted) == min(n,24)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", type=Path, default=CHECK)
    parser.add_argument("--level", type=int, choices=range(3))
    parser.add_argument("--clients", type=int)
    parser.add_argument("--seconds", type=int, default=60)
    parser.add_argument("--runs", type=int, default=10)
    parser.add_argument("--paced", action="store_true")
    parser.add_argument("--reuse", action="store_true")
    parser.add_argument("--count", type=int, default=1000)
    parser.add_argument("--cycles", type=int, default=100)
    parser.add_argument("--action", choices=["snapshot", "status", "health", "capabilities"], default="snapshot")
    parser.add_argument("case", choices=["active", "burst", "churn", "overload"])
    a = parser.parse_args()
    assert 1 <= a.seconds <= 100 and 1 <= a.runs <= 20 and 1 <= a.cycles <= 200
    assert a.clients is None or 1 <= a.clients <= 100
    levels = [a.level] if a.level is not None else [0, 1, 2]
    if a.case == "active":
        for i in range(a.runs):
            order = levels[i%len(levels):]+levels[:i%len(levels)]
            for level in order:
                active(a.check, level, a.seconds, i)
    elif a.case == "burst":
        for level in levels:
            burst(a.check, level, a.clients or TIERS[level][0], a.count, a.action, a.paced, a.reuse)
    elif a.case == "churn":
        churn(a.check, a.clients or 100, a.cycles, a.seconds)
    else:
        overload(a.check, a.clients or 64)
