"""Protect the redacted, mixed-outcome WM migration series. Never launch a session."""
from hashlib import sha256
import json
from pathlib import Path
import re

from wm_performance import costs, require, series

path = Path(__file__).resolve().parents[1] / "docs/performance/wm/interactive"
data = (path / "trials.json").read_bytes()
require((path / "SHA256SUMS").read_text() == sha256(data).hexdigest() + "  trials.json\n", "trial checksum")
samples = json.loads(data)
issues = ["unverified", None, None, "inventory", None, "unverified", "readback"]
require(len(samples) == len(issues), "unexpected run count")
for index, (sample, issue) in enumerate(zip(samples, issues)):
    require(re.fullmatch(r"[0-9a-f]{40}", sample["source"]), "source")
    require(sample.get("writerIssue") == issue and sample["passed"] == (issue is None), "outcome")
    require(sample["shortcuts"] == 56 and sample["screens"] == 2 and sample["restored"], "handoff")
    require(0 < sample["offMS"] <= sample["limitSeconds"] * 1000 + 2000, "interval")
    for cost, (name, n) in zip(sample["costs"], [("guard-and-writer", 2), ("compatibility-streams", 2),
                                                ("suspended-incumbent", 1)], strict=True):
        costs(cost, name, n)
    for group in ("input", "tiling", "hover"):
        for field, item in (sample.get(group) or {}).items():
            if field.endswith("NS"):
                series(item, ("median", "p95", "max"))
    cleanup = sample.get("cleanup")
    if cleanup:
        require((cleanup["targets"] == cleanup["verified"]) == (index != 3), "compensation")
    if index in (4, 6):
        expected = 20 if index == 4 else 11
        require(set(sample["launches"].values()) == {expected}, "launch counts")
        require(sample["tiling"]["retiredWindows"] == expected, "retirement counts")
        require(sample["tiling"]["splits"] == sample["visibleSplits"] == (18 if index == 4 else 10), "splits")
require(samples[-1]["hover"]["verified"] == 20 and samples[-1]["hover"]["unconfirmed"] == 0, "hover")
print("PASS · seven interactive records intact, including four unsuccessful runs and one partial compensation")
