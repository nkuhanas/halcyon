"""Opt-in live status measurement. Prints only aggregate round-trip timings."""
import json
import math
from pathlib import Path
import statistics
import subprocess
import sys
import time


def run(dotfiles, rounds=40):
    clients = ["/opt/homebrew/bin/aerospace", dotfiles / "macos/scripts/aerospace-client.sh"]
    commands = [["list-workspaces", "--focused"],
                ["list-windows", "--all", "--format", "%{workspace} %{window-id}"]]
    results = {f"{c}/{q[0]}": [] for c in ("direct", "wrapper") for q in commands}
    for i in range(rounds):
        for j in range(4):
            k = (j + i) % 4
            client, query = k // 2, commands[k % 2]
            label = f"{('direct', 'wrapper')[client]}/{query[0]}"
            start = time.perf_counter()
            try:
                out = subprocess.check_output([clients[client], *query],
                                              timeout=3, stderr=subprocess.DEVNULL)
            except subprocess.SubprocessError:
                continue
            elapsed = 1000 * (time.perf_counter() - start)
            if out.strip():
                results[label].append(elapsed)
            time.sleep(0.15)
    summary = {}
    for label, times in results.items():
        summary[label] = {"attempts": rounds, "nonempty": len(times)}
        if times:
            summary[label].update(median_ms=round(statistics.median(times), 1),
                                  p95_ms=round(sorted(times)[math.ceil(.95 * len(times)) - 1], 1),
                                  max_ms=round(max(times), 1))
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve())
