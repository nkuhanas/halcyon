"""Separate user-idle one-second bins. Retain only aggregate group data."""
import collections
import json
import re
import statistics
import subprocess
import time

from sample import sample, group


def snapshot():
    rows = sample()
    groups = collections.defaultdict(dict)
    for pid, (_, rss, cpu, _) in rows.items():
        label = group(rows, pid)
        if label in ("sketchybar", "AeroSpace", "LinearMouse", "Karabiner group"):
            groups[label][pid] = (rss, cpu)
    props = subprocess.check_output(["ioreg", "-r", "-c", "IOHIDSystem", "-d", "1"])
    idle = int(re.search(rb'"HIDIdleTime" = (\d+)', props)[1]) / 1e9
    return time.monotonic(), groups, idle


def measure(seconds=300):
    start, prev, _ = snapshot()
    t = start
    bins = collections.defaultdict(list)
    for i in range(seconds):
        time.sleep(max(0, start + i + 1 - time.monotonic()))
        now, groups, idle = snapshot()
        dt = now - t
        if 0.8 <= dt <= 1.2 and idle >= 10 + dt:
            for label, current in groups.items():
                if current.keys() != prev[label].keys():
                    continue
                diff = sum(cpu - prev[label][pid][1] for pid, (_, cpu) in current.items())
                if diff >= 0:
                    bins[label].append((dt, diff, sum(r[0] for r in current.values())))
        t, prev = now, groups
    print(json.dumps({
        "seconds": round(t - start, 2),
        "bins": {label: {
            "count": len(rows),
            "duration": round(sum(r[0] for r in rows), 2),
            "mean_pct_one_core": round(100 * sum(r[1] for r in rows) / sum(r[0] for r in rows), 2),
            "median_mib": round(statistics.median(r[2] for r in rows) / 1024, 1)
        } for label, rows in bins.items()}
    }, indent=2))


if __name__ == "__main__":
    measure()
