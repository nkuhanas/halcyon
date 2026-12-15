"""Build the audit table from redacted per-trial counters. Python 3.11+, no third-party dependencies."""

from collections import defaultdict
import csv
import io
import json
from pathlib import Path
from statistics import median
import sys

HERE = Path(__file__).resolve().parent
BASE = HERE.parent / "evidence"
SUITES = "core events idle scheduling ipc circuit shell native frames provider mux paired sweep interop".split()


def load(folder=BASE):
    return {
        k: [json.loads(x) for x in (folder / (k + ".jsonl")).read_text().splitlines()] for k in SUITES
    }


def key(suite, r):
    return (suite, r["variant"], r["tier"], r.get("mode", ""), r["case"])


def summarize(data):
    timed, profiles = defaultdict(list), {}
    for suite, rows in data.items():
        for r in rows:
            if "p50" not in r:
                continue
            identity = key(suite, r)
            if r.get("traced") or (r.get("aux") and r["trial"] == 5):
                if identity in profiles:
                    raise ValueError(("duplicate profile", identity))
                profiles[identity] = r
            else:
                timed[identity].append(r)
    for identity, rows in sorted(timed.items()):
        suite, variant, tier, mode, name = identity
        traced = profiles.get(identity, {})

        def mid(fn):
            return median(fn(r) for r in rows)

        def pct(field):
            return mid(lambda r: r[field] / divisor)

        n = min(r["n"] for r in rows)
        divisor = 1
        if suite in ("core", "scheduling"):
            batches = {r["ops"] / r["n"] for r in rows}
            if len(batches) != 1:
                raise ValueError("non-uniform batch")
            divisor = int(batches.pop())
        rec = dict(
            suite=suite,
            variant=variant,
            tier=tier,
            mode=mode,
            case=name,
            trials=len(rows),
            total_n=sum(r["n"] for r in rows),
            min_n=n,
            divisor=divisor,
            p50_ns=pct("p50"),
            p95_ns=pct("p95") if n >= 20 else "",
            p99_ns=pct("p99") if n >= 100 else "",
            worst_ns=max(r["max"] for r in rows) / divisor,
            p95_min_ns=min(r["p95"] for r in rows) / divisor if n >= 20 else "",
            p95_max_ns=max(r["p95"] for r in rows) / divisor if n >= 20 else "",
        )
        if "ops" in rows[0]:
            rec.update(
                ops_s=mid(lambda r: r["ops"] * 1e9 / r["wall"]),
                cpu_ns_op=mid(lambda r: r["cpu"] / r["ops"]),
                cpu_pct=mid(lambda r: 100 * r["cpu"] / r["wall"]),
                energy_nj_op=mid(lambda r: r["energy"] / r["ops"]),
                instructions_op=mid(lambda r: r["instructions"] / r["ops"]),
                foot_mib=mid(lambda r: r["foot"] / 2**20),
                peak_mib=max(r["peak"] for r in rows) / 2**20,
                max_growth_bytes=max(r["growth"] for r in rows),
                max_heap_delta_bytes=max(r["heapDelta"] for r in rows),
                interrupt_wakeups_s=mid(lambda r: r["irq"] * 1e9 / r["wall"]),
                package_wakeups_s=mid(lambda r: r["pkg"] * 1e9 / r["wall"]),
                high=max(r["high"] for r in rows),
                completed=sum(r["ops"] for r in rows),
                drops=sum(r["drops"] for r in rows),
                rejects=sum(r["rejects"] for r in rows),
            )
            if traced:
                rec.update(
                    allocs_op=traced["allocs"] / traced["ops"], bytes_op=traced["bytes"] / traced["ops"]
                )
        yield rec


def render(data):
    buf = io.StringIO()
    rows = list(summarize(data))
    fields = list(dict.fromkeys(k for r in rows for k in r))
    out = csv.DictWriter(buf, fields, lineterminator="\n")
    out.writeheader()
    for r in rows:
        out.writerow({k: round(v, 6) if isinstance(v, float) else v for k, v in r.items()})
    return buf.getvalue()


if __name__ == "__main__":
    sys.stdout.write(render(load(Path(sys.argv[1]) if len(sys.argv) > 1 else BASE)))
