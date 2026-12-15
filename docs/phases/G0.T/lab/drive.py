"""Run only the named suite. Results stay in the specified private output directory."""

from pathlib import Path
import json
import os
import subprocess
import sys

from oracle import check

OUT: Path
SUITE: str


def run(args, trace=False, oracle=False, timeout=45):
    env = {k: v for k, v in os.environ.items() if not k.startswith("HAL_LAB_")}
    if trace:
        env["HAL_LAB_ALLOCS"] = "1"
    if oracle:
        env["HAL_LAB_ORACLE"] = "1"
    output = subprocess.check_output(
        [OUT / args[0], *map(str, args[1:])], cwd=OUT, env=env, timeout=timeout
    )
    return [json.loads(line) for line in output.splitlines()]


def batches(candidates, trials=9, tiers=(0, 1, 2), profiles=1):
    for rep in range(trials + profiles):
        for k in range(len(tiers)):
            t = tiers[(rep + k) % len(tiers)]
            offset = (rep + t) % len(candidates)
            for name in candidates[offset:] + candidates[:offset]:
                yield name, t, rep, rep >= trials


def tag(rows, variant, tier, rep):
    for r in rows:
        yield dict(r, variant=variant, tier=tier, trial=rep)


def core():
    def job(name, t):
        return [name, t] if name.endswith("core") else ["bridge", t, name]

    names = ["swiftcore", "rustcore", "full", "hybrid"]
    for trace in [False, True]:
        rows = run(["calibrate"], trace)
        if trace and (rows[1]["allocs"] != 10000 or rows[1]["bytes"] != 2560000):
            raise ValueError("allocator hook unavailable")
        yield from tag(rows, "meter", 0, int(trace))
    for t in range(3):
        for name in names:
            rows = run(job(name, t), oracle=True)
            check(t, rows, name.endswith("core"))
            yield from tag(
                [r if "check" in r else dict(case=r["case"], digest=r["digest"]) for r in rows],
                "oracle-" + name,
                t,
                0,
            )
    outcomes = {}
    for name, t, rep, trace in batches(names):
        rows = run(job(name, t), trace)
        for r in rows:
            key = (t, r.get("case", r.get("check")))
            result = r.get("digest", r)
            if outcomes.setdefault(key, result) != result:
                raise ValueError(("Divergent outcome", key, name, result))
        yield from tag([r for r in rows if "case" in r], name, t, rep)


def events():
    for name, t, rep, trace in batches(["events", "rustcore"], trials=5):
        for mode in ("paced", "flood"):
            rows = run([name, t, mode], trace)
            main = rows[0]
            if main["ops"] + main["drops"] != (60000 if mode == "flood" else [200, 2000, 20000][t]):
                raise ValueError("accounting mismatch")
            if main["high"] > 256 or (mode == "paced" and not rows[-1]["stale"]):
                raise ValueError("queue or stall check")
            yield from tag([dict(r, mode=mode) for r in rows], name, t, rep)


def ipc():
    for name, t, rep, trace in batches(["unix", "pipe", "xpclab"], trials=5):
        cmd = ["xpclab", t] if name == "xpclab" else ["ipc", t, name]
        rows = run(cmd, trace)
        if len(rows) != (4 if name == "xpclab" else 22):
            raise ValueError("Incomplete IPC run")
        yield from tag(rows, name, t, rep)

    for name, t, rep, trace in batches(["peer"], trials=5, tiers=(0,)):
        rows = run([name], trace)
        if len(rows) != 1 or rows[0]["rejects"] != 0:
            raise ValueError("audit token or signing check unavailable")
        yield from tag(rows, name, t, rep)


def interop():
    for name, t, rep, trace in batches(["interop-sw", "interop-rs"], trials=10, tiers=(0,)):
        rows = run([name], trace)
        if [x["case"] for x in rows] != ["objc", "observe", "notify"]:
            raise ValueError("incomplete framework control")
        yield from tag(rows, name, t, rep)


def idle():
    for name, t, rep, trace in batches(["events", "rustcore"], trials=3, tiers=(0,), profiles=0):
        rows = run([name, t, "idle"])
        if len(rows) != 1 or not 11.9e9 < rows[0]["wall"] < 13e9:
            raise ValueError("idle interval not completed")
        yield from tag(rows, name, t, rep)


def scheduling():
    for name, t, rep, trace in batches(["scheduling"], trials=5):
        rows = run([name, t], trace)
        h = {r["case"]: r.get("digest") for r in rows}
        for a, b in [("actorHop", "detached"), ("references", "values"), ("jsonDecode", "plistDecode")]:
            if h[a] != h[b]:
                raise ValueError("scheduling or serialization mismatch")
        yield from tag(rows, name, t, rep)


def shell():
    rendered = {}
    names = ["A", "B", "C", "appKit", "appDelta", "caDraw", "caDelta", "swiftUI", "retained", "hidden"]
    for name, t, rep, trace in batches(names, trials=5):
        row, pixels = run(["shell", t, name], trace)
        # The three cores have identical hosts. Compare pixels only within a rendering family.
        family = next(
            group
            for group in ("ABC", "appKit appDelta", "swiftUI retained", "caDraw caDelta", "hidden")
            if name in group
        )
        outcome = (row["digest"], pixels["raster"])
        if rendered.setdefault((family, t), outcome) != outcome:
            raise ValueError(("Unequal shell result", family, t, name, outcome, rendered[family, t]))
        yield from tag([dict(row, **pixels)], name, t, rep)


def native():
    for name, t, rep, trace in batches(["platform"], trials=5, tiers=(0,)):
        rows = run([name], trace)
        if len(rows) != 5:
            raise ValueError("incomplete OS observations")
        # Retain the OS class count only. Suppress this login's permission preflight.
        rows[-1] = {"classes": rows[-1]["classes"]}
        yield from tag(rows, name, t, rep)
    # Do not retain any user's individual motion, position, identifiers or timeline.
    summaries = []
    for name, t, rep, trace in batches(["graphical"], trials=10, tiers=(0,)):
        rows = run([name], trace, timeout=10)
        if len(rows) != 4:
            raise ValueError("check existing Accessibility trust, do not request it")
        summary = rows.pop()
        if not trace:
            summaries.append(summary)
        yield from tag(rows, name, t, rep)

    def span(key):
        return sorted(r[key] for r in summaries)

    yield dict(
        variant="scenario",
        tier=0,
        trial=0,
        readyNs=span("readyNs"),
        roundTripNs=span("roundTripNs"),
        pressNs=span("pressNs"),
        notifications=sum(span("activationEvents")),
        sameFocus=sum(span("frontSame")),
        samePointer=sum(span("pointerSame")),
        observedDistance=sum(max(0, v) for v in span("distance")),
        pointerUnavailable=span("distance").count(-1),
        exitCount=sum(span("childExit")),
        axSuccess=span("axStatus").count(0),
    )


def frames():
    for name, t, rep, trace in batches(["frames"], trials=5):
        rows = run([name, t], trace)
        if len(rows) != 4:
            raise ValueError("incomplete capture fixture")
        yield from tag(rows, name, t, rep)


def circuit():
    results = {}
    for name, t, rep, trace in batches(["A", "B", "C"]):
        rows = run(["circuit", name, t], trace, timeout=14)
        if sorted(r["case"] for r in rows) != ["dispatch", "staleReply"]:
            raise ValueError("incomplete round trip")
        for r in rows:
            if results.setdefault(t, r["digest"]) != r["digest"]:
                raise ValueError("reply mismatch")
        yield from tag(rows, name, t, rep)


def paired():
    # Counterbalance first, second and third position including all six neighbor orders.
    from itertools import permutations

    expected = {}
    for block in range(3):
        for order, names in enumerate(permutations("ABC")):
            for k in range(3):
                t = (k + order + block) % 3
                for position, name in enumerate(names):
                    row, pixels = run(["shell", t, name])
                    state = (row["digest"], pixels["raster"])
                    if expected.setdefault(t, state) != state:
                        raise ValueError("paired outcome mismatch")
                    yield from tag([dict(row, position=position, **pixels)], name, t, 6 * block + order)


def record(suite):
    path = OUT / f"{SUITE}.jsonl"
    tmp = path.with_suffix(".pending")
    with tmp.open("x") as f:
        for i, r in enumerate(suite()):
            f.write(json.dumps(r, separators=(",", ":")) + "\n")
    tmp.replace(path)
    print(SUITE, i + 1, "records")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: python3 drive.py PRIVATE_OUTPUT SUITE")
    OUT = Path(sys.argv[1]).resolve()
    SUITE = sys.argv[2]
    record(
        {
            "core": core,
            "events": events,
            "ipc": ipc,
            "idle": idle,
            "interop": interop,
            "scheduling": scheduling,
            "shell": shell,
            "native": native,
            "frames": frames,
            "circuit": circuit,
            "paired": paired,
        }[SUITE]
    )
