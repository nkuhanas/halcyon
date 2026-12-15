"""Interleave cached reads, a stalled provider and a deliberately blocked subscriber.

No production endpoint or provider. Synthetic ingress only. Use the production
scheduler, socket, authentication, projection cache and subscriber delivery.
"""
import argparse
from pathlib import Path
import time

from isolated import CHECK, Lab
from live import emit
from load import TIERS, clients, expect, gather
from meter import delta, lib, quantiles, sample


def measure(check, level, read_hz, trial):
    readers, rate = TIERS[level]
    seconds = 10
    attempts = read_hz*seconds
    period = 1_000_000_000//read_hz
    with Lab(check, level) as lab:
        healthy = clients(lab, readers, str(seconds+4), mode="tap")
        expect(healthy, b"ready")
        # Keep three simultaneous, distinct scheduling costs. Warm each socket
        # before measuring. No client has more than one in-flight read.
        types = ("snapshot", "status", "health")
        actors = [clients(lab, 1, str(attempts), action, mode="reuse")[0] for action in types]
        expect(actors, b"ready")
        blocked = lab.start("watch", "--seconds", "10", "--limit", "1000", mode="blocked")
        h0 = lab.wait(lambda r: r["health"]["watches"] == readers+1)["health"]
        assert h0["leases"] == len(types)
        before = sample([lab.pid])
        start = lib.clock_gettime_nsec_np(6) + 100_000_000
        for i, actor in enumerate(actors):
            actor.stdin.write(f"go {start + i*6_000_000} {period}\n".encode())
            actor.stdin.flush()
        pulse = "." * (rate//100)
        slow = False
        trigger = None
        late = []
        for tick in range(100*seconds):
            deadline = start + tick*10_000_000
            left = deadline - lib.clock_gettime_nsec_np(6)
            if left > 0:
                time.sleep(left/1e9)
            late.append(max(0, lib.clock_gettime_nsec_np(6)-deadline))
            if tick == 100:
                # Include a client already blocked on output during the pause.
                lab.send("s")
                trigger = time.monotonic()
            if tick == 175:
                r = lab.query("status")
                slow = r["quality"] == "stale" and r["refreshing"]
                probe_ms = r["clientNs"]/1e6
                held_ms = (time.monotonic()-trigger)*1000
                lab.send("u")
            lab.send(pulse)
        work = gather(actors)
        catch_up = lab.wait(lambda r: r["health"]["hints"] - h0["hints"] >= seconds*rate)
        elapsed = (lib.clock_gettime_nsec_np(6)-start)/1e9 + .1
        cost = delta(before, sample([lab.pid]), elapsed)
        assert blocked.wait(timeout=2) == 0
        h = catch_up["health"]
        notices = gather(healthy)
    outcomes = {}
    for action, result in zip(types, work):
        rows = {k:quantiles(result[k], 1e6) for k in ("elapsed","admit","queued","scheduled","late")}
        outcomes[action] = dict(offered=result["attempts"], completed=len(result["elapsed"]),
                                rejected=result["rejected"], failed=result["failed"], successMs=rows)
    gaps = sum(r["gaps"] for r in notices)
    deliveries = quantiles([v for r in notices for v in r["publication"]], 1e6)
    end = lab.health
    emit("mixed", level=level, trial=trial, readHz=read_hz, watches=readers, blocked=1, expectedDisconnects=1,
         limitsAtStart=dict(leases=h0["leases"], watches=h0["watches"]),
         offeredHints=seconds*rate, receivedHints=h["hints"]-h0["hints"],
         pauseMs=round(held_ms, 3), cachedMs=probe_ms, staleDuringPause=slow,
         injectionLateMs=quantiles(late,1e6), timedOutClients=end["timedOutClients"],
         cancelled=end["operations"]["cancelled"], slowReads=end["slowReads"],
         maxInFlight=end["maxInFlight"], sourceGaps=end["sourceGaps"], healthyGaps=gaps,
         healthyDeliveryMs=deliveries, observer=cost, reads=outcomes,
         peakBytes=end["peakBytes"], totals=end["operations"])
    assert all(x["offered"] == x["completed"] == attempts and not x["failed"] and not x["rejected"]
               for x in outcomes.values())
    assert all(r["changes"] > 0 and r["seeds"] == 1 for r in notices)
    assert slow and probe_ms < 250 and h["hints"]-h0["hints"] == seconds*rate
    assert end["operations"]["cancelled"] == end["timedOutClients"] == 1
    assert not gaps and not end["sourceGaps"] and end["maxInFlight"] == end["slowReads"] == 1


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", type=Path, default=CHECK)
    parser.add_argument("--level", type=int, choices=range(3))
    parser.add_argument("--read-hz", type=int, choices=(2,50), default=50)
    parser.add_argument("--trial", type=int, choices=range(3), default=0)
    args = parser.parse_args()
    for level in (range(3) if args.level is None else [args.level]):
        measure(args.check, level, args.read_hz, args.trial)
