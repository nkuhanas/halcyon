"""Independent split comparison, process determinism and fixture link boundary."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
CORPUS = ROOT / "tests/fixtures/planner"


def run(*args):
    return subprocess.run(args, check=True, capture_output=True, timeout=90, cwd=ROOT).stdout


def verify_inputs():
    # Read the recorded calls as data. Never import or execute a historical probe.
    original = json.loads((ROOT / "docs/discovery/evidence/splits.json").read_text())
    inputs = json.loads((CORPUS / "p0.json").read_text())
    expected = json.loads((CORPUS / "expected.json").read_text())
    assert inputs["arrival"] == 30 and inputs["gap"] == 0 and inputs["space"] == "owner.9"
    assert len(inputs["cases"]) == len(original) == len(expected) == 12
    assert len({row["name"] for row in original}) == 12
    for record, data, result in zip(original, inputs["cases"], expected):
        assert record["name"] == data["name"] == result["name"]
        assert record["pointer"] == data["pointer"]
        assert record["explicitAnchor"] == data.get("hint")
        assert data["recent"] == {None: [], "before": [20, 10], "after": [30, 20]}[record["history"]]
        saved = record["history"] and record["explicitAnchor"] != 20
        assert data["anchorBounds"] == [0, 0] + ([600, 960] if saved else record["frame"])
        assert result["focus"] == 0
        if record["status"]:
            assert record["status"] == 7 and not data["eligible"]
            assert record["swaps"] == record["layouts"] == []
            assert result["side"] == "joinDenied" and result["order"] == [10, 20]
            assert result["rects"] == [[-600, 0, 600, 960], [0, 0, 600, 960]]
        else:
            assert data["eligible"]
            side = result["side"]
            assert record["layouts"] == ["h_tiles" if side in {"left", "right"} else "v_tiles"]
            width, height = record["frame"]
            default = "right" if width >= height else "down"
            assert record["swaps"] == ([] if side == default else [side])
    assert [row["focusRequests"] for row in original if row["status"]] == [1, 0]
    return expected


def main(exes):
    if not __debug__ or not exes:
        raise SystemExit("run with assertions enabled and at least one halcyon-plan-fixtures path")
    expected = verify_inputs()
    for folder, imports in [("packages/planner", {"DesktopCore"}),
                            ("tests/planner", {"DesktopCore", "Foundation", "WindowPlanner"})]:
        for path in (ROOT / folder).glob("*.swift"):
            code = path.read_text()
            assert set(re.findall(r"\bimport\s+(\w+)", code)) <= imports, path
            assert not re.search(r"\b(Process|NSTask|Date|ContinuousClock|DispatchTime|AeroSpaceReader|"
                                 r"NSApplication|NSScreen|CGEvent|posix_spawn|system|dlopen)\b", code), path
    reference = None
    seeds = (0, 1, 14891, 271828, 4294967295)
    for exe in exes:
        binary = Path(exe).resolve()
        nm = run("xcrun", "nm", binary)
        libraries = run("xcrun", "otool", "-L", binary)
        assert b"WindowPlanner" in nm and b"DesktopCore" in nm
        for forbidden in (b"AeroSpaceReader", b"LocalSystem", b"Observer", b"Qualification",
                          b"AppKit", b"PlatformSimulator", b"Delegation", b"OfflineDesktop",
                          b"_AXUIElement", b"_posix_spawn", b"_CGEvent", b"_NSScreen"):
            assert forbidden not in nm + libraries, forbidden
        for seed in seeds:
            payload = run(binary, CORPUS, str(seed), "--json")
            assert json.loads(payload)["splits"] == expected
            if reference is None:
                reference = payload
            assert reference == payload, (exe, seed)
    print(f"PASS · P0 10 exact geometries + 2 inert refusals · {len(seeds)*len(exes)} independent runs "
          f"· canonical SHA-256 {hashlib.sha256(reference).hexdigest()}")


if __name__ == "__main__":
    main(sys.argv[1:])
