"""Independent normative model for full read/timeout/reconnect traces. No desktop access."""

from pathlib import Path
import argparse
import hashlib
import json
import subprocess


def rng(seed):
    mask = 2**64 - 1
    x = seed
    while True:
        x = (x + 0x9E3779B97F4A7C15) & mask
        v = x
        v = ((v ^ (v >> 30)) * 0xBF58476D1CE4E5B9) & mask
        v = ((v ^ (v >> 27)) * 0x94D049BB133111EB) & mask
        yield v ^ (v >> 31)


def trace(spec, seed):
    rnd = rng(seed)
    n = spec["slots"]
    epoch, high, time, last, focused, counts = 1, 0, 0, None, "-", "-"
    timed_out = False
    for number in range(spec["stepsPerSeed"]):
        event = next(rnd) % 10
        time += next(rnd) % 61
        order = max(0, high + next(rnd) % 6 - 2)
        f = next(rnd) % n + 1
        members = [next(rnd) % n + 1 for _ in range(next(rnd) % 50)]
        if number == 0:
            row = [0, time]
        elif event == 0:
            epoch += 1
            high, last, focused, counts = 0, None, "-", "-"
            row = [1, time]
        elif event == 1:
            row = [4, time]
        else:
            fail = event in (2, 3)
            row = [3 if fail else 2, time, order, f, *members]
            if order > high:
                high, timed_out = order, fail
                if not fail:
                    focused, last = f"owner.{f}", time
                    counts = ",".join(str(members.count(i)) for i in range(1, n + 1))
        quality = "unavailable" if last is None else (
            "stale" if timed_out or time - last >= spec["ttl"] else "verified"
        )
        yield json.dumps(row), f"{epoch} {high} {quality} {focused} {counts}"


def main():
    args = argparse.ArgumentParser()
    args.add_argument("binary", type=Path)
    args.add_argument("--start", type=int)
    opts = args.parse_args()
    spec = json.loads(Path(__file__).with_name("fixtures").joinpath("replay.json").read_text())
    first = opts.start if opts.start is not None else spec["firstSeed"]
    rows = [r for s in range(first, first + spec["seeds"]) for r in trace(spec, s)]
    inputs, expected = zip(*rows)
    output = subprocess.run(
        [opts.binary.resolve(), "oracle"], input="\n".join(inputs) + "\n", capture_output=True,
        check=True, text=True, timeout=60
    ).stdout
    for i, (got, want) in enumerate(zip(output.splitlines(), expected, strict=True)):
        if got != want:
            seed, step = divmod(i, spec["stepsPerSeed"])
            raise ValueError((seed + first, step, got, want))
    print(f"PASS · {len(rows)} observations from {spec['seeds']} seeds beginning at {first} ·",
          hashlib.sha256(output.encode()).hexdigest())


if __name__ == "__main__":
    main()
