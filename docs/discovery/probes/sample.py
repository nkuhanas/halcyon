"""Sample process names and cumulative counters only. No arguments or window data."""
import collections
import json
import statistics
import subprocess
import time


def sample():
    data = subprocess.check_output(
        ["ps", "-Aco", "pid=,ppid=,rss=,time=,comm="], text=True, errors="replace")
    rows = {}
    for line in data.splitlines():
        fields = line.split(maxsplit=4)
        if len(fields) != 5:
            continue
        pid, parent, rss, cpu, name = fields
        if not rss.isdecimal():
            continue
        try:
            seconds = sum(float(part) * 60**i for i, part in enumerate(reversed(cpu.split(":"))))
        except ValueError:
            continue
        rows[pid] = (parent, int(rss), seconds, name)
    return rows


def group(rows, pid):
    name = rows[pid][3]
    if name in ("AeroSpace", "sketchybar", "aerospace", "LinearMouse", "ghostty"):
        return name
    if name.startswith(("Karabiner-", "org.pqrs.Karabiner-")):
        return "Karabiner group"
    if name in ("Tailscale", "io.tailscale.ipn.macsys.network-extension"):
        return "Tailscale group"
    for _ in range(8):
        pid = rows[pid][0]
        if pid not in rows:
            break
        if rows[pid][3] == "sketchybar":
            return "bar descendants except aerospace"
    return None


def measure(duration=120, interval=0.25):
    groups = collections.defaultdict(dict)
    samples = []
    started = time.monotonic()
    while True:
        rss = collections.Counter()
        rows = sample()
        for pid, (_, mem, cpu, _) in rows.items():
            label = group(rows, pid)
            if not label:
                continue
            rss[label] += mem
            counters = groups[label].setdefault(pid, [cpu, cpu, 0])
            counters[1] = cpu
            counters[2] += 1
        samples.append(rss)
        elapsed = time.monotonic() - started
        if elapsed >= duration:
            break
        time.sleep(max(0, interval * len(samples) - elapsed))
    results = {}
    for label, procs in groups.items():
        stable = [p for p in procs.values() if p[2] == len(samples)]
        results[label] = {
            "pids_seen": len(procs),
            "continuous": len(stable),
            "continuous_cpu_pct_one_core": round(100 * sum(p[1] - p[0] for p in stable) / elapsed, 2),
            "median_group_rss_mib": round(statistics.median(s[label] for s in samples) / 1024, 1),
            "max_group_rss_mib": round(max(s[label] for s in samples) / 1024, 1),
        }
    print(json.dumps(dict(seconds=round(elapsed, 2), samples=len(samples), groups=results), indent=2))


if __name__ == "__main__":
    measure()
