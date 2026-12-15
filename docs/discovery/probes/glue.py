"""macOS only. Exercise pinned dotfiles with fake WM, geometry, app and bar."""
import json
import math
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

from reference import read

CLIENT = r"""#!/bin/bash
set -eu
echo "$*" >> "$HOME/calls"
case "$1" in
  list-workspaces) cat "$HOME/workspace" ;;
  eval) echo "${2:10:1}" > "$HOME/workspace" ;;
  workspace) echo "$2" > "$HOME/workspace" ;;
  list-windows)
    case "$2" in
      --focused)
        if [[ "$4" == '%{workspace}' ]]; then echo 3; else echo 20; fi ;;
      --workspace) printf '10\th_tiles\n20\th_tiles\n30\th_tiles\n' ;;
      --all)
        case "$4" in
          *app-name*) printf '30\t3\th_tiles\tProbe\torg.example.probe\n' ;;
          *bundle-id*)
            if [[ ! -e "$HOME/before" ]]; then touch "$HOME/before"
            elif [[ "$SCENARIO" == race && ! -e "$HOME/injected" ]]; then
              touch "$HOME/injected"
              /bin/bash "$HOME/focus-workspace.sh" 9
            else printf '30\torg.example.probe\t3\n'; fi ;;
          *) printf '30\t3\n' ;;
        esac ;;
    esac ;;
esac
"""
GEOMETRY = r"""#!/bin/bash
printf 'mouse\t1100\t100\nwindow\t10\t0\t0\t750\t960\n'
printf 'window\t20\t750\t480\t750\t480\nwindow\t30\t750\t0\t750\t480\n'
"""
CASES = {
    "navigate": (["focus-workspace.sh", "8"], "eval workspace 8"),
    "move": (["move-focused-window.sh", "right"], "move-mouse window-force-center"),
    "insert": (["dwindle-insert.sh"], "join-with --window-id 30 down"),
    "launch": (["launch-window.sh", "application", "org.example.probe", "/usr/bin/true"],
               "focus --window-id 30"),
    "race": (["launch-window.sh", "application", "org.example.probe", "/usr/bin/true"],
             "eval workspace 9"),
}


def prepare(base):
    for name in {args[0] for args, _ in CASES.values()} | {"workspace-intent.sh"}:
        src = read("scripts/" + name).decode()
        src = src.replace("/opt/homebrew/bin/sketchybar", "/nonexistent/fixture-bar")
        (base / name).write_text(src)
    for name, script in {"aerospace-client.sh": CLIENT,
                         ".local/bin/aerospace-window-geometry": GEOMETRY,
                         "solo-window.sh": "exit 0", "refresh-focus-geometries.sh": "exit 0"}.items():
        path = base / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(script)
        path.chmod(0o700)


def trial(base, case, args, expected):
    for key in ("calls", "before", "injected"):
        (base / key).unlink(missing_ok=True)
    (base / "workspace").write_text("3\n")
    env = dict(HOME=str(base), TMPDIR=str(base), PATH="/usr/bin:/bin:/usr/sbin:/sbin",
               SCENARIO=case, AEROSPACE_WINDOW_ID="30", AEROSPACE_INSERT_ANCHOR_ID="20",
               AEROSPACE_INSERT_DIRECTION="up", AEROSPACE_WORKSPACE_INTENT_ROOT=str(base / "intent"))
    start = time.perf_counter()
    subprocess.run(["/bin/bash", *args], env=env, cwd=base, check=True, timeout=6, capture_output=True)
    elapsed = (time.perf_counter() - start) * 1000
    calls = (base / "calls").read_text().splitlines()
    if not any(c.startswith(expected) for c in calls):
        raise ValueError((case, calls))
    if case == "race":
        pending = (base / "intent/current.tsv").read_text().strip().split("\t")
        if pending[-2:] != ["settled", "9"] or (base / "workspace").read_text().strip() != "3":
            raise ValueError(("Expected stale workspace restoration", calls))
    return elapsed, calls


def run():
    results = {}
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        prepare(base)
        for case, (args, expected) in CASES.items():
            trials = [trial(base, case, args, expected) for _ in range(20)]
            ms = sorted(t for t, _ in trials)
            results[case] = dict(samples=len(ms), median_ms=round(statistics.median(ms), 1),
                                 p95_ms=round(ms[math.ceil(len(ms) * .95) - 1], 1),
                                 calls=sorted({len(calls) for _, calls in trials}),
                                 trace=trials[-1][1])
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    run()
