"""Compare deterministic outcomes and local arm64 code across fresh scratch builds."""

from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys

BINS = "bridge calibrate circuit events frames graphical ipc peer platform rustcore scheduling shell swiftcore xpclab".split()
FIELDS = "case variant tier trial n ops digest check graph tree drops rejects".split()
COUNTS = {"core": 1432, "circuit": 180}


def stable(directory):
    result = {}
    for suite, n in COUNTS.items():
        lines = (directory / f"{suite}.jsonl").read_text().splitlines()
        if len(lines) != n:
            raise ValueError(f"incomplete {suite} run")
        # Two processes report the circuit. stdout order can differ, multiplicities matter.
        selected = []
        for line in lines:
            row = json.loads(line)
            selected.append(json.dumps({k: row[k] for k in FIELDS if k in row}, sort_keys=True))
        result[suite] = sha256(json.dumps(sorted(selected)).encode()).hexdigest()
    return result


def parts(path):
    subprocess.run(["codesign", "--verify", "--strict", path], check=True)
    header = subprocess.check_output(["xcrun", "otool", "-l", path], text=True)
    sections = re.findall(
        r"sectname __text\s+segname __TEXT\s+addr \S+\s+size (\S+)\s+offset (\d+)", header
    )
    if len(sections) != 1:
        raise ValueError("expected exactly one __TEXT,__text section")
    size, offset = (int(x, 0) for x in sections[0])
    data = path.read_bytes()
    if size <= 0 or offset + size > len(data):
        raise ValueError("invalid text section bounds")
    return data, data[offset : offset + size]


def pair(a, b, names):
    files, code = [], []
    for name in names:
        x, m = parts(a / name)
        y, n = parts(b / name)
        if x != y:
            files.append(name)
        if m != n:
            code.append(name)
    return {"compared": len(names), "fileDifferences": files, "textDifferences": code}


def run(standard1, standard2, diag1, diag2, bundle1, bundle2):
    baseline = stable(standard1)
    if any(stable(directory) != baseline for directory in (standard2, diag1, diag2)):
        raise ValueError("behavior changed")
    for app in (bundle1, bundle2):
        subprocess.run(["codesign", "--verify", "--strict", app], check=True)
    return {
        "standard": pair(standard1, standard2, BINS),
        "diagnostic": pair(diag1, diag2, BINS),
        "swiftPM": pair(bundle1, bundle2, ["Contents/MacOS/Fixture"]),
        "outcomes": baseline,
        "builds": 4,
        "recordsPerBuild": COUNTS,
    }


if __name__ == "__main__":
    if len(sys.argv) != 7:
        raise SystemExit("usage: builds.py STANDARD1 STANDARD2 DIAG1 DIAG2 TEST1.app TEST2.app")
    print(json.dumps(run(*map(Path, sys.argv[1:])), indent=2))
