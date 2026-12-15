"""Exercise different ad hoc code identities across isolated local sockets.

Pass a separately built halcyon-check from the same trusted source tree at a
different checkout path. No production endpoint, observation or provider.
"""
import argparse
from pathlib import Path
import subprocess as sub

from isolated import CHECK, Lab
from live import emit


def identity(path):
    sub.run(["/usr/bin/codesign", "--verify", "--strict", path], check=True, timeout=5)
    info = sub.run(["/usr/bin/codesign", "-dv", "--verbose=4", path], capture_output=True,
                   check=True, timeout=5)
    hashes = [line for line in info.stderr.splitlines() if line.startswith(b"CDHash=")]
    assert len(hashes) == 1 and len(hashes[0]) > 7
    return hashes[0]


def check_pair(host, other):
    with Lab(host) as lab:
        baseline = lab.query("snapshot")
        attempt = sub.run([other, *lab.command("snapshot", "--json")[1:]],
                          stdin=sub.DEVNULL, capture_output=True, timeout=4)
        assert attempt.returncode == 1 and b"unauthorized" in attempt.stderr and not attempt.stdout
        answer = lab.wait(lambda r: r["health"]["rejectedPeers"] == 1)
        assert answer["session"] == baseline["session"] and answer["health"]["operations"]["rejected"] == 0
        again = lab.query("snapshot")
        assert again["session"] == baseline["session"] and again["windows"] == baseline["windows"]
    h = lab.health
    assert h["rejectedPeers"] == 1 and h["operations"]["offered"] == h["operations"]["completed"]
    emit("buildCheck", other="unauthorized", viewBytes=len(attempt.stdout),
         own="unchanged", beforeAdmission=h["rejectedPeers"], totals=h["operations"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", type=Path, default=CHECK)
    parser.add_argument("--other", type=Path, required=True)
    args = parser.parse_args()
    if identity(args.check) == identity(args.other):
        parser.error("the builds have the same code identity, so this case is unqualified")
    check_pair(args.check, args.other)
    check_pair(args.other, args.check)
