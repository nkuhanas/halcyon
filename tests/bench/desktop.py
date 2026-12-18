"""Collect a matched pair of observations. Never change a running process."""
import json
import os
from pathlib import Path
import subprocess as sub
import sys


def needed(value):
    if not value:
        sys.exit("The expected WM, bar or Input cohort changed. Discard this measurement.")


def members(name, parent=None):
    args = ["/usr/bin/pgrep", "-U", str(os.getuid()), "-x", name]
    if parent:
        args[1:1] = ["-P", parent]
    out = sub.run(args, capture_output=True, text=True, timeout=3)
    needed(out.returncode in (0, 1))
    return out.stdout.split()


def one(*args):
    group = members(*args)
    needed(len(group) == 1 and group[0].isdigit())
    return group[0]


def cohort(option=None):
    wm = json.loads(sub.check_output(["tools/wm.sh", "status", "--json"], timeout=4))
    bar = json.loads(sub.check_output(["tools/bar.sh", "status", "--json"], timeout=4))
    view = bar.get("view") or {}
    login = wm.get("login") or {}
    count = login.get("shortcuts", 0)
    needed(wm.get("active") and 1 <= count <= 64 and count == login.get("expectedShortcuts", count)
           and login.get("profileRevision") == view.get("profileRevision") and view.get("nativeWM")
           and view.get("banks") == view.get("confirmed") == wm["login"]["screens"])
    guard = one("halcyon-wm", "1")
    worker = one("halcyon-wm", guard)
    supervisor = one("halcyon-bar", "1")
    result = [supervisor, one("halcyon-bar", supervisor), guard, worker]
    if option:
        parent = one("halcyon-input", "1")
        result.append(parent)
        # --keyboard and --native-awake require the keyboard child. --input samples it when present.
        if option != "--input" or members("halcyon-input", parent):
            result.append(one("halcyon-input", parent))
            report = json.loads(sub.check_output([str(Path.home() / "Applications/Halcyon Input.app"
                                                      / "Contents/MacOS/halcyon-input"),
                                                  "--keyboard-status"], timeout=3))
            needed(report["mode"] == "ready" and report["connected"] and str(report["pid"]) == parent
                   and report["profile"] == login["profileRevision"])
        needed(len(members("halcyon-input")) == len(result) - 4)
    if option == "--native-awake":
        needed(view.get("displayGuard") == "held")
    return result


if __name__ == "__main__":
    option = sys.argv[2] if len(sys.argv) == 3 else None
    needed(len(sys.argv) in (2, 3) and option in (None, "--input", "--keyboard", "--native-awake")
           and Path(sys.argv[1]).name == "measure")
    try:
        start = cohort(option)
        rows = sub.check_output([sys.argv[1], option or "--desktop", *start], timeout=165, stderr=sub.PIPE)
        needed(start == cohort(option) and len(rows.splitlines()) == 2)
    except (sub.CalledProcessError, sub.TimeoutExpired, json.JSONDecodeError):
        # Exception text contains the full argument vector, including local
        # process identifiers. Never print it or publish a partial interval.
        sys.exit("Desktop observation was interrupted. Discard this measurement.")
    sys.stdout.buffer.write(rows)
