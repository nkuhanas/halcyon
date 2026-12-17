"""Check aggregate navigation, reflow and suite cost records. No live reads."""
from hashlib import sha256
import json
from pathlib import Path

from outline_cost import check_pair

ARCHIVE = Path(__file__).resolve().parents[1] / "docs/performance/navigation"
CONTROL = ARCHIVE.parent / "outline/press.jsonl"
SAMPLES = ("initial", "selection", "reflow")
RECEIPTS = ("interaction", "reflow-receipt")
INTERVALS = ("interaction", "reflow")


def check_samples(name):
    record = json.loads((ARCHIVE / f"{name}.json").read_bytes())
    for field in ("unchangedNS", "transactionNS", "changedGuardBatchNS"):
        series = sorted(record.pop(field))
        assert len(series) == 1000 and all(type(n) is int and n > 0 for n in series)
        print(name, field, "p50/p95/p99/max ns", *(series[i] for i in (499, 949, 989, 999)))
    assert record == dict(windows=4, iterations=1000, warmup=32, comparisonsPerBatch=256,
                          unchanged=1000, fastReads=0, oldReads=2000)


def check_receipt(name):
    data = json.loads((ARCHIVE / f"{name}.json").read_bytes())
    before = name == "interaction"
    assert set(data) == {"closes", "navigation", "reflows", "refused", "unmatched", "verifiedFits"}
    assert data["refused"] == data["unmatched"] == 0 and data["verifiedFits"] == int(before)
    nav = data["navigation"]
    assert nav["received"] == nav["verified"] + nav.get("unchanged", 0) == (26 if before else 15)
    assert nav["withheld"] == nav["coalesced"] == nav["superseded"] == nav["deferred"] == 0
    assert nav["fromStream"] == 2 and nav["cursorMatched"] == (2 if before else 1)
    assert data["closes"] == dict(sent=5, removed=5, hidden=0, noReply=int(before), unresolved=0, pending=0)
    reflows = data["reflows"]
    assert reflows["removals"] == reflows["retiredWindows"] == data["closes"]["removed"]
    t = reflows["missingToReflowNS"]
    assert 0 < t["median"] <= t["p95"] == t["max"]
    print(name, "5 verified removals, missing-to-reflow median/p95/max ms",
          *(t[k] / 1e6 for k in ("median", "p95", "max")))


def verify():
    assert sha256(CONTROL.read_bytes()).hexdigest() == (
        "d961644a4595304a0027d23a8e2b6f3c4dac80cdbc68014c0fb4c4d05b43e95f")
    files = {f"{n}.json" for n in (*SAMPLES, *RECEIPTS)} | {f"{n}.jsonl" for n in INTERVALS}
    assert files == {p.name for p in ARCHIVE.glob("*.json*")}
    for line in (ARCHIVE / "SHA256SUMS").read_text().splitlines():
        digest, name = line.split()
        assert name in files
        files.remove(name)
        path = ARCHIVE / name
        assert not path.is_symlink() and sha256(path.read_bytes()).hexdigest() == digest
    assert not files
    for sample in SAMPLES:
        check_samples(sample)
    for name in RECEIPTS:
        check_receipt(name)
    check_pair(CONTROL)
    for name in INTERVALS:
        check_pair(ARCHIVE / f"{name}.jsonl")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run python3 -B tests/navigation_cost.py with assertions enabled")
    verify()
