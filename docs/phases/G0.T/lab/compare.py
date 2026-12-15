"""Check semantic compatibility before comparing timing. No live I/O."""

from collections import Counter
from pathlib import Path
import re
import sys
from aggregate import key, load, summarize
from oracle import check
from scenarios import require


def inventory(data):
    return Counter(
        (key(s, r), r["trial"], r.get("traced"))
        if "case" in r
        else ((s, r["variant"], r["tier"], r.get("check")), r["trial"], None)
        for s, rows in data.items()
        for r in rows
    )


def check_counters(data):
    # Limit the archive to aggregate numbers, short fixture tags and synthetic signatures.
    numeric = set(
        """allocs axSuccess bytes cancelled check classes clientCpuNs completed connections cpu
        droppedProviders drops energy exitCount failures first flat foot gaps growth heapDelta height high
        identityReused instructions invalid irq json max n notifications observedDistance ops p50 p95 p99
        peak pkg plist pngBytes pointerUnavailable position rejects respawned resumed sameFocus samePointer
        serverEpochs stale tier timeouts traced trial unchanged wall width""".split()
    )
    for rows in data.values():
        for row in rows:
            for field, x in row.items():
                if field in numeric:
                    ok = type(x) is int
                elif field == "aux":
                    ok = type(x) is bool
                elif field in ("pressNs", "roundTripNs", "readyNs", "controlNs"):
                    ok = (
                        type(x) is list
                        and len(x) == 10
                        and all(type(i) is int and i >= 0 for i in x)
                        and x == sorted(x)
                    )
                elif field == "ns":
                    ok = (
                        type(x) is dict
                        and set(x) == {"50", "95", "100"}
                        and all(type(i) is int for i in x.values())
                        and 0 < x["50"] <= x["95"] <= x["100"]
                    )
                elif field in ("case", "variant", "mode"):
                    ok = isinstance(x, str) and re.fullmatch(r"[A-Za-z0-9.-]{1,32}", x)
                elif field in ("digest", "graph", "tree", "raster"):
                    ok = isinstance(x, str) and re.fullmatch(
                        r"[a-f0-9]{16}" if field == "digest" else r"[0-9]{1,20}", x
                    )
                else:
                    ok = False
                require(ok, "unexpected evidence field or content")


def validate(data):
    check_counters(data)
    core = data["core"]
    for t in range(3):
        for who in ("swiftcore", "rustcore", "full", "hybrid"):
            rows = [r for r in core if r["tier"] == t and r["variant"] == "oracle-" + who]
            check(t, rows, who.endswith("core"))
            require(
                len(rows) == (36 if who.endswith("core") else 3 if who == "full" else 1),
                "oracle coverage",
            )
    cal = next(r for r in core if r["variant"] == "meter" and r["case"] == "malloc" and r["traced"])
    require((cal["allocs"], cal["bytes"]) == (10000, 2560000), "allocation calibration")
    outcomes = {}
    for suite, rows in data.items():
        for r in rows:
            v = r["variant"]
            t = r["tier"]
            name = r.get("case")
            if "p50" not in r:
                continue
            require(r["n"] > 0 and 0 <= r["p50"] <= r["p95"] <= r["p99"] <= r["max"], "order statistics")
            if "ops" in r:
                require(r["ops"] > 0 and r["wall"] > 0, "empty measurement")
                if suite not in ("events", "sweep"):
                    require(r["drops"] == r["rejects"] == 0, "unexpected failures")
            if suite == "core" and v != "meter" or suite == "circuit":
                identity = (suite, t, name if suite == "core" else "circuit")
                require(outcomes.setdefault(identity, r["digest"]) == r["digest"], "unequal work")
            if suite in ("shell", "paired"):
                family = next(
                    x
                    for x in ("ABC", "appDelta appKit", "caDraw caDelta", "swiftUI retained", "hidden")
                    if v in x
                )
                outcome = (r["digest"], r["raster"])
                require(outcomes.setdefault((family, t), outcome) == outcome, "pixel mismatch")
            if suite == "ipc" and name == "concurrent":
                require(r["high"] == [6, 24, 100][t], "client count")
            if suite == "idle":
                require(11.9e9 < r["wall"] < 13e9, "idle duration")
    for t in range(3):
        for v in "ABC":
            positions = Counter(
                r["position"] for r in data["paired"] if r["tier"] == t and r["variant"] == v
            )
            require(positions == {0: 6, 1: 6, 2: 6}, "order balancing")

    for suite in ("events", "sweep"):
        for r in data[suite]:
            if r["case"] not in ("flood", "paced"):
                continue
            rate = int(r["mode"]) if suite == "sweep" else [100, 1000, 10000][r["tier"]]
            offered = 60000 if r["case"] == "flood" else 2 * rate
            require(r["ops"] + r["drops"] == offered and r["high"] <= 256, "queue accounting")
            aux = {
                q["case"]: q
                for q in data[suite]
                if all(q[k] == r[k] for k in ("mode", "variant", "tier", "trial"))
            }
            stats = aux["feedStats"]
            require(stats["droppedProviders"] <= r["drops"], "drop partition")
            if r["case"] == "paced" and suite == "events":
                require(r["drops"] == 0 and stats["stale"] == aux["duringStall"]["n"] > 0, "paced loss")
                require(stats["gaps"] > 0 and stats["resumed"] > 0, "gap recovery")
    direct = Counter((r["variant"], r["trial"], r["case"]) for r in data["interop"])
    require(
        direct
        == Counter(
            (v, trial, case)
            for v in ("interop-sw", "interop-rs")
            for trial in range(11)
            for case in ("objc", "observe", "notify")
        ),
        "direct binding coverage",
    )
    require(
        all(
            r["n"] == r["ops"] == 4000
            and int(r["digest"], 16) == 4064
            and r["traced"] == int(r["trial"] == 10)
            for r in data["interop"]
        ),
        "direct binding counts",
    )
    s = next(r for r in data["native"] if r["variant"] == "scenario")
    require(s["exitCount"] == s["axSuccess"] == 10, "child action or completion")
    for field in ("pressNs", "roundTripNs", "readyNs"):
        require(len(s[field]) == 10, "child timings")
    frames = [r for r in data["frames"] if "pngBytes" in r]
    require(
        len(frames) == 18
        and all(
            r["pngBytes"] > 0
            and (r["width"], r["height"]) == [(1280, 720), (1920, 1080), (3840, 2160)][r["tier"]]
            for r in frames
        ),
        "image output",
    )
    p = data["provider"][0]
    require(p["completed"] == 30 and p["failures"] == p["timeouts"] == 0, "provider")
    m = data["mux"][0]
    require(m["connections"] == m["unchanged"] == 10 and m["respawned"] == 2, "tmux")


def compare(old, new):
    require(inventory(old) == inventory(new), "changed or missing trials")
    validate(new)

    def workload(data):
        # These are deterministic. Scheduling/renderer fingerprints are validated within a run.
        return Counter(
            (key(suite, row), row["trial"], row["n"], row["ops"], row["digest"])
            for suite in ("core", "circuit", "shell", "paired")
            for row in data[suite]
            if "ops" in row
        )

    require(workload(old) == workload(new), "workload or deterministic outcome changed")

    def table(data):
        return {
            tuple(r[k] for k in ("suite", "variant", "tier", "mode", "case")): r for r in summarize(data)
        }

    before = table(old)
    after = table(new)
    issues = []

    def observations(data):
        status = next(r for r in data["native"] if r["variant"] == "scenario")
        result = {
            k: status[k]
            for k in (
                "sameFocus",
                "samePointer",
                "observedDistance",
                "pointerUnavailable",
                "notifications",
            )
        }
        result["classes"] = sorted(r["classes"] for r in data["native"] if "classes" in r)
        result["identityReused"] = data["mux"][0]["identityReused"]
        return result

    prior, current = observations(old), observations(new)
    for k in prior:
        if prior[k] != current[k]:
            issues.append(("observation", k, prior[k], current[k]))
    for suite in ("shell", "paired"):
        if Counter((key(suite, r), r["raster"]) for r in old[suite]) != Counter(
            (key(suite, r), r["raster"]) for r in new[suite]
        ):
            issues.append((suite, "raster changed"))
    provider = [data["provider"][0]["ns"]["95"] for data in (old, new)]
    if provider[1] > max(provider[0] * 1.25, provider[0] + 5000000):
        issues.append(("provider", "pair_p95_ns", *provider))
    for identity, b in before.items():
        suite, v, t, mode, case = identity
        n = after[identity]
        if suite == "sweep" or mode == "flood" or suite == "idle":
            continue
        for k, ratio, floor in [
            ("p95_ns", 1.25, 500),
            ("cpu_ns_op", 1.30, 1000),
            ("peak_mib", 1.20, 2),
            ("allocs_op", 1.20, 0.5),
        ]:
            u = b.get(k)
            if u in (None, ""):
                continue
            x = n[k]
            if x > max(u * ratio, u + floor):
                issues.append((identity, k, u, x))
    return issues


if __name__ == "__main__":
    result = compare(load(), load(Path(sys.argv[1])))
    for record in result:
        print("REVIEW", record)
    print("semantic checks passed,", len(result), "comparison flags")
    sys.exit(2 if result else 0)
