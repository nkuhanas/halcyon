"""Isolated observer cost and scheduled status latency. No live clients or desktop events."""
import argparse
from pathlib import Path
import resource
import time

from isolated import CHECK, Lab
from live import emit
from load import TIERS, clients, expect, gather
from meter import delta, fds, lib, memory, quantiles, sample

SECOND = 1_000_000_000
WINDOW = 10


def startup(reference):
    # Lab.query reaps only this caller's CLI child during each timed interval.
    # The two independent owners stay alive until both streams have finished.
    def cpu():
        r = resource.getrusage(resource.RUSAGE_CHILDREN)
        return r.ru_utime + r.ru_stime

    assert reference.name == "halcyon-check" and not reference.samefile(CHECK)
    wall = [[], []]
    cores = [[], []]
    with Lab(reference) as prior, Lab(CHECK) as corrected:
        both = [prior, corrected]
        for pair in range(210):
            for i in (range(2) if pair % 2 == 0 else reversed(range(2))):
                before = cpu()
                start = time.perf_counter_ns()
                reply = both[i].query("status")
                elapsed = time.perf_counter_ns() - start
                cost = cpu() - before
                assert reply["origin"] == "cached" and not reply.get("error")
                if pair >= 10:
                    wall[i].append(elapsed)
                    cores[i].append(cost * 1000)
        sizes = [memory(sample([lab.pid])) for lab in both]
    for i, lab in enumerate(both):
        emit("startup", version=("baseline", "candidate")[i], warmups=10,
             elapsedMs=quantiles(wall[i], 1e6), cliCpuMs=quantiles(cores[i]),
             observer=sizes[i], totals=lab.health["operations"])


def idle():
    for trial in range(3):
        with Lab() as lab:
            time.sleep(3)
            f0 = fds(lab.pid)
            before = sample([lab.pid])
            start = time.monotonic()
            time.sleep(600)
            after = sample([lab.pid])
            stats = delta(before, after, time.monotonic() - start)
            f1 = fds(lab.pid)
            assert lab.p.poll() is None
        extra = lab.health["refreshes"] - lab.initial["health"]["refreshes"]
        emit("idleHost", trial=trial, metrics=stats, fdBefore=f0, fdAfter=f1, extraRefresh=extra)
        assert not extra and f1 <= f0


def wait_until(ns):
    left = ns - lib.clock_gettime_nsec_np(6)
    if left > 0:
        time.sleep(left / SECOND)
    return max(0, lib.clock_gettime_nsec_np(6) - ns)


def schedule(client, start, rate):
    client.stdin.write(f"go {start} {SECOND // rate}\n".encode())
    client.stdin.flush()


def status(level, mode, trial):
    """One warmed owner client, no special scheduler rights. Rotate the background workload."""
    population, rate = TIERS[level]
    pulse = "." * (rate // 100)
    peers = 0 if mode == "alone" else population - 1
    # Extra reads keep every process alive through the counter sample. Only requests
    # scheduled inside the ten-second window contribute to the owner's percentiles.
    desired = 10 * WINDOW
    with Lab(CHECK, level) as lab:
        owner, = clients(lab, 1, str(desired + 3), "status", mode="reuse")
        if mode == "watch":
            background = clients(lab, peers, str(WINDOW + 4), mode="tap")
        else:
            background = clients(lab, peers, str(2 * WINDOW + 2), "snapshot", mode="reuse")
        group = [owner, *background]
        expect(group, b"ready")
        lab.send(pulse)
        lab.wait(lambda r: r["health"]["hints"] >= len(pulse))
        time.sleep(.4)
        h0 = lab.query("health")["health"]
        assert h0["watches"] == (peers if mode == "watch" else 0)
        assert h0["leases"] == (1 + (peers if mode == "poll" else 0))
        cohort = [p.pid for p in group]
        initial = lib.clock_gettime_nsec_np(6) + 100_000_000
        schedule(owner, initial, 10)
        if mode == "poll":
            # Align the first read. Stagger the others over each half-second.
            for i, proc in enumerate(background):
                schedule(proc, initial + i * SECOND // (2 * peers), 2)
        wait_until(initial - 10_000_000)
        before_clients, before = sample(cohort), sample([lab.pid])
        start = time.monotonic()
        late = []
        for i in range(WINDOW * 100):
            late.append(wait_until(initial + i * 10_000_000))
            lab.send(pulse)
        wait_until(initial + WINDOW * SECOND)
        elapsed = time.monotonic() - start
        host = delta(before, sample([lab.pid]), elapsed)
        consumers = delta(before_clients, sample(cohort), elapsed)
        primary, *others = gather(group, timeout=20)
        received = lab.query("health")["health"]["hints"] - h0["hints"]
    for r in ([primary, *others] if mode == "poll" else [primary]):
        assert r["attempts"] == len(r["elapsed"]) and not (r["failed"] or r["rejected"])
    assert primary["attempts"] == desired + 3
    if mode == "watch":
        assert all(r["seeds"] == 1 and not r["gaps"] and r["changes"] > 0 for r in others)
    assert received == WINDOW * rate and not lab.health["sourceGaps"]
    totals = lab.health["operations"]
    assert not (totals["unresolved"] or totals["undelivered"] or totals["cancelled"])
    assert totals["rejected"] == h0["operations"]["rejected"]
    timings = {k: quantiles(primary[k][:desired], 1e6)
               for k in ("admit", "queued", "late", "elapsed", "scheduled")}
    assert all(r["n"] == desired for r in timings.values())
    emit("owner", mode=mode, level=level, trial=trial, clients=1 + peers,
         receivedHints=received, observer=host, consumers=consumers,
         backgroundChanges=sum(r["changes"] for r in others) if mode == "watch" else 0,
         totals=totals, setupRejections=h0["operations"]["rejected"],
         ownerMs=timings, injectionLateMs=quantiles(late, 1e6))


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("qualification requires assertions")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("case", choices=("idle", "status", "startup"))
    parser.add_argument("--reference", type=Path, help="trusted baseline halcyon-check for startup only")
    args = parser.parse_args()
    if (args.case == "startup") != (args.reference is not None):
        parser.error("only startup requires --reference")
    if args.case == "startup":
        startup(args.reference)
    elif args.case == "idle":
        idle()
    else:
        order = ["alone", "watch", "poll"]
        for run in range(3):
            for tier in (0, 1):
                for traffic in order[run:] + order[:run]:
                    status(tier, traffic, run)
