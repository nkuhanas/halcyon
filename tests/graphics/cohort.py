"""Synchronize two independent hidden controllers. No user content enters the report."""
import argparse
import json
from pathlib import Path
import select
import subprocess as sub
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "bench"))
from meter import delta, gone, sample, tree


def read(client):
    if not select.select([client.stdout], [], [], 12)[0]:
        raise TimeoutError("fixture synchronization")
    data = client.stdout.readline()
    if not data:
        raise AssertionError(f"missing record, exit {client.poll()}")
    return json.loads(data)


def run(executable, n):
    group = []
    try:
        for _ in range(n):
            group.append(sub.Popen([executable, "--cohort"], stdin=sub.PIPE, stdout=sub.PIPE,
                                   stderr=sub.DEVNULL, bufsize=0))
        for p in group:
            ready = read(p)
            if ready.get("trusted") == 0:
                raise SystemExit("Existing Accessibility trust required. No prompt requested.")
            assert ready == {"ready": 1}
        tasks = [pid for p in group for pid in tree(p.pid)]
        assert len(set(tasks)) == 2*n
        before = sample(tasks)
        start = time.monotonic()
        for p in group:
            p.stdin.write(b"go\n")
        ranges = [read(p) for p in group]
        elapsed = time.monotonic() - start
        after = sample(tasks)
        overlap = min(r["ended"] for r in ranges) - max(r["began"] for r in ranges)
        assert overlap > 0
        rows = [read(p) for p in group]
        for p in group:
            assert p.wait(timeout=4) == 0
        gone({pid: v["proc_start_abstime"] for pid, v in before.items()})
        print(json.dumps({"case": "offscreen", "pairs": n, "tasksExited": 2*n,
                          "overlapMs": round(overlap/1e6, 3), "cost": delta(before, after, elapsed),
                          "results": rows}, sort_keys=True))
    finally:
        for p in group:
            if p.poll() is None:
                p.terminate()
            p.wait(timeout=3)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("assertions required")
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    x = parser.parse_args()
    for n in [1, 2]:
        run(x.binary.resolve(), n)
