"""Reproduce R1 windows into a private directory. Never import results into Git."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def run(folder, name, *argv, append=False):
    # Inherit stderr. A failing trial stays in the result directory and ends
    # the run. No shell, retry-on-failure loop, or selective sampling.
    print(name, file=sys.stderr, flush=True)
    with (folder/name).open("ab" if append else "xb") as output:
        subprocess.run(argv, check=True, stdout=output, cwd=ROOT, stdin=subprocess.DEVNULL)


def reproduce(folder, suite):
    def freeze(name):
        src = ROOT/".build"/"release"/name
        path = folder/name
        shutil.copy2(src, path)
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", path], check=True)
        print(name, hashlib.sha256(path.read_bytes()).hexdigest(), flush=True)
        return path

    check = freeze("halcyon-check")
    python = (sys.executable, "-B")
    if suite == "live":
        binary = freeze("halcyon")
        for case in ("smoke", "faults", "latencies", "resources", "rates", "watched", "ownership"):
            run(folder, case, *python, HERE/"production.py", "--live", "--binary", binary, case)
        run(folder, "absence", *python, HERE/"absence.py", "--live", "--binary", binary)
        run(folder, "idle", *python, HERE/"live.py", "--live", "--binary", binary, "idle")
        return

    def load(name, case, *flags, append=False):
        run(folder, name, *python, HERE/"load.py", "--check", check, case, *flags, append=append)

    if suite == "active":
        load("active", "active")
        return
    if suite == "mixed":
        contention_trials(folder, check)
        return

    if suite == "recheck":
        return discovery_trials(folder, check)
    run(folder, "costs", check, "costs")
    run(folder, "isolated", *python, HERE/"isolated.py", "--check", check)
    load("overload", "overload")
    load("churn", "churn")
    for i in range(3):
        for mode in ("pace", "burst"):
            for reuse in (i == 1, i != 1):
                opts = ["--paced"] if mode == "pace" else []
                if reuse:
                    opts.append("--reuse")
                load(("reuse-" if reuse else "") + f"{mode}-{i}", "burst", *opts)
    discovery_trials(folder, check)


def contention_trials(folder, check):
    for trial in range(3):
        for hz in ((50,2) if trial != 1 else (2,50)):
            run(folder, "mixed", sys.executable, "-B", HERE/"contention.py", "--check", check,
                "--trial", str(trial), "--read-hz", str(hz), append=True)


def discovery_trials(folder, check):
    for i in range(3):
        for level in (0, 1):
            for reuse in (i == 1, i != 1):
                opts = ["--reuse"] if reuse else []
                run(folder, "capabilities", sys.executable, "-B", HERE/"load.py", "--check", check,
                    "burst", "--level", str(level), "--action", "capabilities", "--paced", *opts, append=True)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("assertions required")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", choices=("isolated", "active", "mixed", "recheck", "live"))
    parser.add_argument("--live", action="store_true", help="Opt in to passive live observation and owner fault tests")
    a = parser.parse_args()
    if a.live != (a.suite == "live"):
        parser.error("only the live suite requires --live")
    os.umask(0o077)
    folder = Path(tempfile.mkdtemp(prefix="halcyon-r1-", dir="/private/tmp"))
    print("Private results", folder, flush=True)
    reproduce(folder, a.suite)
    subprocess.run([sys.executable, "-B", ROOT/"tests"/"evidence.py", "--suite", a.suite,
                    "--folder", folder], cwd=ROOT, check=True)
