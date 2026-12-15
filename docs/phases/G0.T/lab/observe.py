"""Opt-in elapsed cost of two AeroSpace client calls. No titles, actions, logs or persistent collector."""

import json
import math
import resource
import subprocess
import time

client = "/opt/homebrew/bin/aerospace"


def classify(rows):
    """Verify unique exact bank names separately from other backend workspaces."""
    bank = {str(i).encode() for i in range(1, 21)}
    private = {b"0"} | {b"solo" + name for name in bank}
    names = set(rows)
    if len(rows) != len(names) or b"" in names:
        return "malformed"
    if not bank <= names:
        return "missing"
    if names == bank:
        return "banks"
    return "additional" if names - bank - private else "internal-name"


def pair():
    started = time.perf_counter()
    deadline = started + 2
    calls = [
        ("list-workspaces", "--all", "--format", "%{workspace}"),
        ("list-windows", "--all", "--format", "%{window-id}%{tab}%{workspace-is-visible}"),
    ]
    valid = True
    for args in calls:
        output = subprocess.check_output(
            [client, *args],
            timeout=max(0.001, deadline - time.perf_counter()),
            stdin=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        if args[0] == "list-workspaces":
            rows = output.splitlines()
            valid &= classify(rows) in ("banks", "internal-name", "additional")
        else:
            for row in output.splitlines():
                token, shown = row.split(b"\t")
                valid &= token.isdigit() and shown in (b"true", b"false")
    return time.perf_counter() - started, valid


def run():
    samples = []
    failures = timeouts = 0
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    for i in range(30):
        try:
            seconds, valid = pair()
            samples.append(round(seconds * 1e9))
            failures += int(not valid)
        except subprocess.TimeoutExpired:
            timeouts += 1
        except (ValueError, OSError, subprocess.CalledProcessError):
            failures += 1
        if failures or timeouts:
            break
        time.sleep(0.25)
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    rates = (
        {str(p): sorted(samples)[math.ceil(len(samples) * p / 100) - 1] for p in (50, 95, 100)}
        if samples
        else {}
    )
    print(
        json.dumps(
            dict(
                variant="aeroPair",
                tier=0,
                trial=0,
                completed=len(samples),
                first=samples[0] if samples else None,
                ns=rates,
                clientCpuNs=round(
                    1e9 * (after.ru_utime + after.ru_stime - usage.ru_utime - usage.ru_stime)
                ),
                failures=failures,
                timeouts=timeouts,
            )
        )
    )


if __name__ == "__main__":
    run()
