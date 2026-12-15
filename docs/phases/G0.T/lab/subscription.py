"""Opt-in check for initial notifications and closing our own CLI child. No action or activity log."""

import json
import math
import os
import resource
import select
import subprocess
import time

from observe import client

EVENTS = ("focus-changed", "focused-monitor-changed", "focused-workspace-changed")


def once():
    start = time.monotonic_ns()
    expiry = start + 2_000_000_000
    p = subprocess.Popen(
        [client, "subscribe", *EVENTS],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        bufsize=0,
        close_fds=True,
    )
    first = None
    remainder = b""
    seen = set()
    received = 0
    try:
        while len(seen) < len(EVENTS):
            timeout = (expiry - time.monotonic_ns()) / 1e9
            if timeout <= 0 or not select.select([p.stdout], [], [], timeout)[0]:
                raise TimeoutError("initial event deadline")
            buf = os.read(p.stdout.fileno(), 4096)
            received += len(buf)
            if not buf or received > 16384:
                raise ValueError("short or oversized feed")
            remainder += buf
            while b"\n" in remainder:
                line, remainder = remainder.split(b"\n", 1)
                msg = json.loads(line)
                if msg.get("_event") not in EVENTS or not isinstance(msg.get("workspace"), str):
                    raise ValueError("unexpected event shape")
                seen.add(msg["_event"])
                first = first or time.monotonic_ns() - start
        ready = time.monotonic_ns()
        if p.poll() is not None:
            raise ValueError("unexpected disconnect")
    finally:
        stop = time.monotonic_ns()
        try:
            p.terminate()
            p.wait(timeout=0.5)
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait(timeout=1)
            raise
        finally:
            p.stdout.close()
    return first, ready - start, time.monotonic_ns() - stop


def cpu():
    r = resource.getrusage(resource.RUSAGE_CHILDREN)
    return round((r.ru_utime + r.ru_stime) * 1e9)


def main():
    used = cpu()
    results = []
    for _ in range(30):
        results.append(once())
        time.sleep(0.25)
    out = {"trials": len(results), "terminatedAndReaped": len(results), "clientCpuNs": cpu() - used}
    for name, values in zip(("firstNs", "allThreeNs", "reapNs"), zip(*results), strict=True):
        out[name] = {str(k): sorted(values)[math.ceil(len(values) * k / 100) - 1] for k in [50, 95, 100]}
    print(json.dumps(out, indent=2))


if __name__ == "__main__":
    main()
