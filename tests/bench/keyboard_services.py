"""Supplement the desktop sampler for services outside the login user's UID.

Only ps CPU time (10 ms granularity) and RSS are available. No phys_footprint
or wakeup estimate. Record an aggregate only for the same process lifetimes.
"""
import json
import os
import subprocess
import sys
import time


def sample():
    expected = {"Karabiner-VirtualHIDDevice-Daemon", "Karabiner-Core-Service",
                "org.pqrs.Karabiner-DriverKit-VirtualHIDDevice"}
    info = subprocess.check_output(["/bin/ps", "-Ao", "pid=,uid=,time=,rss=,comm="], text=True, timeout=4)
    result = {}
    for line in info.splitlines():
        pid, uid, cpu, rss, path = line.split(None, 4)
        name = path.rsplit("/", 1)[-1]
        if name not in expected or int(uid) == os.getuid():
            continue
        minutes, seconds = cpu.split(":")
        result[(pid, uid, name)] = (int(minutes) * 60 + float(seconds), int(rss) * 1024)
    return result


def main():
    if sys.argv[1:] != ["--live"]:
        sys.exit("requires explicit --live")
    first = sample()
    start = time.monotonic()
    for _ in range(2):
        time.sleep(60)
        last = sample()
        end = time.monotonic()
        if last.keys() != first.keys() or len(first) not in (0, 3):
            sys.exit("Service cohort incomplete or changed")
        cpu = sum(last[p][0] - first[p][0] for p in first)
        print(json.dumps(dict(processes=len(first), elapsedSeconds=end-start,
                              cpuPercentOfOneCore=cpu * 100 / (end-start),
                              residentBytesAtStart=sum(a[1] for a in first.values()),
                              residentBytesAtEnd=sum(a[1] for a in last.values()))), flush=True)
        start, first = end, last


if __name__ == "__main__":
    main()
