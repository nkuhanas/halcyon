"""Collect a matched pair of observations. Never change a running process."""
import json
import os
import re
from pathlib import Path
import subprocess as sub
import sys


def needed(value):
    if not value:
        sys.exit("The expected WM, bar or standby cohort changed. Discard this measurement.")


def members(name, parent=None, suffix=None):
    args = ["/usr/bin/pgrep", "-U", str(os.getuid()), "-x", name]
    if parent:
        args[1:1] = ["-P", parent]
    if suffix:
        args = ["/usr/bin/pgrep", "-U", str(os.getuid()), "-f", "^/bin/bash .*/macos/scripts/" + suffix + "$"]
        if parent:
            args[1:1] = ["-P", parent]
    out = sub.run(args, capture_output=True, text=True, timeout=3)
    needed(out.returncode in (0, 1))
    return out.stdout.split()


def one(*args):
    group = members(*args)
    needed(len(group) == 1 and group[0].isdigit())
    return group[0]


def monitor_hold(pointer, view, result):
    needed(view.get("displayGuard") == "held")
    job = sub.run(["/bin/launchctl", "list", "io.nightstand.sleep-display"], capture_output=True,
                  text=True, timeout=3)
    if pointer == "--native-awake":
        needed(job.returncode == 113)
        return
    match = re.search(r'"PID" = (\d+);', job.stdout)
    needed(job.returncode == 0 and match)
    pid = match.group(1)
    needed(sub.check_output(["/bin/ps", "-p", pid, "-o", "command="], timeout=2,
                            text=True).strip() == "/usr/bin/caffeinate -di")
    result.append(pid)


def cohort(pointer=None):
    hold = pointer in ("--legacy-awake", "--native-awake")
    requested = pointer
    if hold:
        pointer = "--keyboard"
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
    if pointer:
        needed(wm["incumbent"] == "absent")
        chosen, absent = ("LinearMouse", "halcyon-input") if pointer == "--linearmouse" else ("halcyon-input", "LinearMouse")
        needed(not members(absent))
        if chosen == "halcyon-input":
            parent = one(chosen, "1")
            result.append(parent)
            if pointer == "--keyboard" or (pointer == "--input" and members(chosen, parent)):
                result.append(one(chosen, parent))
                report = json.loads(sub.check_output([str(Path.home() / "Applications/Halcyon Input.app"
                                                          / "Contents/MacOS/halcyon-input"),
                                                      "--keyboard-status"], timeout=3))
                needed(report["mode"] == "ready" and report["connected"] and str(report["pid"]) == parent
                       and report["profile"] == login["profileRevision"])
            needed(len(members(chosen)) == len(result) - 4)
        else:
            result.append(one(chosen))
        if pointer in ("--karabiner", "--keyboard"):
            for name in ("Karabiner-Console-User-Server", "Karabiner-Core-Service"):
                # pgrep truncates long Darwin process names. Match the full
                # executable path, then independently verify it in the sampler.
                ids = sub.run(["/usr/bin/pgrep", "-U", str(os.getuid()), "-f", r"^/.*/" + name + r"( |$)"],
                              text=True, capture_output=True, timeout=3)
                needed(ids.returncode in (0, 1))
                users = ids.stdout.split()
                needed(len(users) == (1 if pointer == "--karabiner" else 0))
                result += users
    elif wm["incumbent"] == "disabled":
        watch = one("bash", "1", r"dwindle-watch\.sh")
        shell = one("bash", watch, r"dwindle-watch\.sh")
        result += [one("aerospace", guard), one("aerospace", worker), one("AeroSpace", "1"),
                   watch, shell, one("aerospace", shell)]
    else:
        needed(wm["incumbent"] == "absent")
    if hold:
        monitor_hold(requested, view, result)
    return result


if __name__ == "__main__":
    pointer = sys.argv[2] if len(sys.argv) == 3 else None
    needed(len(sys.argv) in (2, 3) and pointer in (None, "--linearmouse", "--input", "--karabiner", "--keyboard",
                                                "--legacy-awake", "--native-awake")
           and Path(sys.argv[1]).name == "measure")
    try:
        start = cohort(pointer)
        rows = sub.check_output([sys.argv[1], pointer or "--desktop", *start], timeout=165, stderr=sub.PIPE)
        needed(start == cohort(pointer) and len(rows.splitlines()) == 2)
    except (sub.CalledProcessError, sub.TimeoutExpired, json.JSONDecodeError):
        # Exception text contains the full argument vector, including local
        # process identifiers. Never print it or publish a partial interval.
        sys.exit("Desktop observation was interrupted. Discard this measurement.")
    sys.stdout.buffer.write(rows)
