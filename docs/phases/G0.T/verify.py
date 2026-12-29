"""Offline evidence and decision consistency. No app, provider, benchmark or network operations."""

import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent / "lab"))
import aggregate
import builds
import compare
import scenarios
from scenarios import require

PHASE = Path(__file__).resolve().parent
ROOT = PHASE.parents[2]
EVIDENCE = PHASE / "evidence"

REV = "97f47e4eea46ea464454a1b06d1cbeb2267f2162"
DRAFT = "23d9a9a2892327d99f9b9fcbabb8361623c2dcafb189642cf0ff9e52d11c4806"
# These documents moved on after the gate. The record is checked as this commit sealed it.
SEALED = "867219a"
LIVING = {
    "SPEC.md",
    "docs/deltas/HAL-DELTA-0001.md",
    "docs/phases/G0.T/04-delta-register.md",
    "docs/phases/G0.T/README.md",
    "docs/phases/G0.T/disposition.md",
    "docs/phases/G0.T/verify.py",
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sealed(name):
    if name not in LIVING:
        return digest(ROOT / name)
    show = subprocess.run(["git", "show", f"{SEALED}:{name}"], cwd=ROOT, capture_output=True, check=True)
    return hashlib.sha256(show.stdout).hexdigest()


def manifest():
    paths = [
        p
        for p in PHASE.rglob("*")
        if p.is_file()
        and p.name != "SHA256SUMS"
        and "__pycache__" not in p.parts
        and p.name != ".DS_Store"
    ]
    paths += [
        ROOT / p
        for p in (
            "SPEC.md",
            "SPEC-0.1.0.md",
            "docs/decisions/HAL-ADR-0001.md",
            "docs/deltas/HAL-DELTA-0001.md",
        )
    ]
    return "".join(f"{sealed(str(p.relative_to(ROOT)))}  {p.relative_to(ROOT)}\n" for p in sorted(paths))


def rows(path, pattern):
    return re.findall(r"^\| (" + pattern + r")\b", path.read_text(), re.M)


def documents():
    require(digest(ROOT / "SPEC-0.1.0.md") == DRAFT, "archived SPEC")
    require((PHASE / "SHA256SUMS").read_text() == manifest(), "gate evidence hash drift")
    for i in range(1, 7):
        require(len(list(PHASE.glob(f"{i:02}-*.md"))) == 1, f"missing gate part {i}")
    for path in [ROOT / "SPEC.md", PHASE / "disposition.md", PHASE / "06-gate-decision.md"]:
        require(REV in path.read_text(), f"{path.name} missing disposition revision")
    for path in [ROOT / "SPEC.md", PHASE / "02-contract-bundle.md"]:
        require(
            rows(path, r"HAL-\d+") == [f"HAL-{i:02}" for i in range(1, 16)],
            f"{path.name} requirement coverage",
        )
    require(
        rows(PHASE / "disposition.md", r"D\d+") == [f"D{i:02}" for i in range(1, 24)], "owner decisions"
    )
    capabilities = rows(PHASE / "sovereignty.md", r"C\d+")
    require(capabilities == [f"C{i:02}" for i in range(1, 87)], "capability extension")
    adr = ROOT / "docs/decisions/HAL-ADR-0001.md"
    require(
        len(
            re.findall(
                r"^\| ", adr.read_text().split("## Layer decisions")[1].split("## Dependencies")[0], re.M
            )
        )
        == 26,
        "24 required layer decisions",
    )
    for path in [
        *PHASE.glob("*.md"),
        PHASE / "lab/README.md",
        ROOT / "SPEC.md",
        adr,
        ROOT / "deltas/HAL-DELTA-0001.md",
    ]:
        width = None
        for n, line in enumerate(path.read_text().splitlines(), 1):
            if not line.startswith("|"):
                width = None
                continue
            columns = re.split(r"(?<!\\)\|", line)
            width = width or len(columns)
            require(width == len(columns) and not columns[-1], f"table {path.name} line {n}")
    require(
        "Pending" in (PHASE / "06-gate-decision.md").read_text(), "disposition changed, review verifier"
    )


def challenge(data):
    # Exercise failure paths independently of the file hashes.
    broken = dict(data, core=data["core"][1:])
    require(compare.inventory(broken) != compare.inventory(data), "lost sample undetected")
    changed = dict(data, native=[*data["native"][:-1], dict(data["native"][-1], sameFocus=9)])
    require(
        compare.compare(data, changed) == [("observation", "sameFocus", 10, 9)], "missing focus warning"
    )
    for suite, idx, patch in [
        ("core", 4, {"digest": "0000000000000000"}),
        ("paired", 0, {"raster": "0"}),
        ("native", -1, {"axSuccess": 9}),
        ("native", 0, {"extraPayload": "forbidden"}),
        ("interop", 2, {"n": 3999}),
        ("frames", 3, {"width": 1}),
        ("events", 0, {"drops": 1}),
        ("scheduling", 0, {"p50": -1}),
    ]:
        broken = dict(data)
        broken[suite] = data[suite].copy()
        broken[suite][idx] = dict(broken[suite][idx], **patch)
        try:
            compare.validate(broken)
        except ValueError:
            continue
        raise ValueError(f"undetected problem in {suite}")


def evidence():
    data = aggregate.load()
    compare.validate(data)
    require(sum(map(len, data.values())) == 3718, "record inventory")
    require(len(list(aggregate.summarize(data))) == 399, "series inventory")
    require((EVIDENCE / "metrics.csv").read_text() == aggregate.render(data), "table drift")
    require(json.loads((EVIDENCE / "scenarios.json").read_text()) == scenarios.run(), "scenario drift")
    repeat = json.loads((EVIDENCE / "builds.json").read_text())
    require(repeat["builds"] == 4 and repeat["recordsPerBuild"] == builds.COUNTS, "build inventory")
    require(repeat["outcomes"] == builds.stable(EVIDENCE), "build outcome drift")
    for label, names in [
        ("standard", builds.BINS),
        ("diagnostic", builds.BINS),
        ("swiftPM", ["Contents/MacOS/Fixture"]),
    ]:
        record = repeat[label]
        require(record["compared"] == len(names), "incomplete rebuild comparison")
        require(
            set(record["textDifferences"]) <= set(record["fileDifferences"]) <= set(names),
            "bad rebuild evidence",
        )
    lifecycle = json.loads((EVIDENCE / "subscription.json").read_text())
    require(
        set(lifecycle)
        == {"trials", "terminatedAndReaped", "clientCpuNs", "firstNs", "allThreeNs", "reapNs"},
        "subscription fields",
    )
    require(
        lifecycle["trials"] == lifecycle["terminatedAndReaped"] == 30 and lifecycle["clientCpuNs"] > 0,
        "child accounting",
    )
    for field in ["firstNs", "allThreeNs", "reapNs"]:
        quant = lifecycle[field]
        require(
            set(quant) == {"50", "95", "100"} and 0 < quant["50"] <= quant["95"] <= quant["100"],
            "subscription quantiles",
        )
    require(
        all(lifecycle["firstNs"][q] <= lifecycle["allThreeNs"][q] for q in ["50", "95", "100"]),
        "subscription ordering",
    )
    challenge(data)


if __name__ == "__main__":
    documents()
    evidence()
    print("G0.T offline OK · 15 requirements, 23 dispositions, 86 capabilities, 24 layers")
    print(
        "3,718 records, 399 series, independent reference, 40,320 admission orders and negative controls"
    )
    print("No live checks or activation. G0.T awaits owner review.")
