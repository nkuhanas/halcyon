"""Two finite models for the overload failure. No live effects, timers or application code."""

from collections import Counter
from itertools import permutations


def interleavings():
    # Two slots include room for an outcome until verification. A/B/C are independent.
    # a supersedes foreground intent, b revokes a background grant, c cancels a request.
    # Each lower-case event fences only its own request and never requires a free slot.
    reasons = dict(A="superseded", B="revoked", C="cancelled")
    totals = Counter()
    accepted = 0
    admitted_results = Counter()
    for prefix in permutations("ABCabcDV"):
        trace = "".join(prefix) + "DV"  # issue and finish any remaining work
        pending, terminal, fences = {}, {}, set()
        dispatched = set()
        for event in trace:
            if event in reasons:
                if event in fences:
                    terminal[event] = reasons[event]
                elif len(pending) == 2:
                    terminal[event] = "busy"
                else:
                    pending[event] = "queued"
                    accepted += 1
            elif event == "D":
                for key in pending:
                    if pending[key] == "queued":
                        pending[key] = reasons[key] if key in fences else "issued"
                        if key not in fences:
                            dispatched.add(key)
            elif event == "V":
                for key, state in list(pending.items()):
                    if state == "queued":
                        continue
                    if state == "issued":
                        state = "unknown" if key in fences else "verified"
                    terminal[key] = state
                    admitted_results[terminal[key]] += 1
                    del pending[key]
            else:
                fences.add(event.upper())

        # Independent interval calculation using positions of grant, fence, issue and completion.
        expected, release = {}, []
        for key in sorted(reasons, key=trace.index):
            arrival, stop = trace.index(key), trace.index(key.lower())
            issue = trace.index("D", arrival)
            confirm = trace.index("V", issue)
            if stop < arrival:
                expected[key] = reasons[key]
            elif sum(t > arrival for t in release) >= 2:
                expected[key] = "busy"
            else:
                release.append(confirm)
                expected[key] = (
                    reasons[key] if stop < issue else "unknown" if stop < confirm else "verified"
                )
        valid_dispatch = {key for key, result in expected.items() if result in ("verified", "unknown")}
        if pending or terminal != expected or dispatched != valid_dispatch:
            raise ValueError((trace, terminal, expected))
        totals.update(terminal.values())
    if (
        sum(totals.values()) != 40320 * 3
        or sum(admitted_results.values()) != accepted
        or min(totals[k] for k in (*reasons.values(), "unknown", "verified", "busy")) <= 0
    ):
        raise ValueError("missing outcome")
    return dict(
        orders=40320, reserved=accepted, reservedResults=dict(admitted_results), allResults=dict(totals)
    )


def pressure(order):
    # Same ready set every turn. One request per client, with 32 reserved outcome slots.
    # Client 0 reads nothing. Its single receipt holds a slot for four turns before expiry.
    completed = [0] * 100
    waiting = [0] * 100
    worst = refused = expired = peak = 0
    held = {}
    cursor = 0
    for wave in range(120):
        admitted = []
        start = {"fixed": 0, "stride": 32 * wave, "resume": cursor}[order]
        for step in range(100):
            client = (step + start) % 100
            if client in held or len(held) == 32:
                refused += 1
                waiting[client] += 1
                if client:
                    worst = max(worst, waiting[client])
            else:
                held[client] = wave
                admitted.append(client)
                waiting[client] = 0
        cursor = (admitted[-1] + 1) % 100
        peak = max(peak, len(held))
        for client in admitted:
            completed[client] += 1
            if client:
                del held[client]
        if wave - held.get(0, wave) >= 3:
            del held[0]
            expired += 1
    if sum(completed) + refused != 12000 or peak > 32 or expired + len(held) != completed[0]:
        raise ValueError("unaccounted request or retained receipt")
    return dict(
        completed=sum(completed),
        busy=refused,
        peak=peak,
        neverServed=completed.count(0),
        minimumResponsive=min(completed[1:]),
        maximumResponsive=max(completed[1:]),
        longestResponsiveRefusalStreak=worst,
        expired=expired,
        heldAtEnd=len(held),
    )


def cases():
    fixed, rotated, resumed = map(pressure, ("fixed", "stride", "resume"))
    if (
        fixed["neverServed"] != 68
        or rotated["neverServed"]
        or rotated["longestResponsiveRefusalStreak"] != 6
        or resumed["neverServed"]
        or resumed["longestResponsiveRefusalStreak"] > 3
        or resumed["maximumResponsive"] - resumed["minimumResponsive"] > 1
    ):
        raise ValueError("fairness counterexample changed")
    return dict(races=interleavings(), fixed=fixed, stride=rotated, resume=resumed)
