"""Opt-in, read-only production checks. Stop and fault only our own processes.

All fixture outputs, samples and transcripts stay in memory. Reports contain only
aggregate measurements, fixed domain labels and test outcomes.
"""
import argparse
import contextlib
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import resource
import signal
import subprocess as sub
import time

from live import BINARY, emit, query, ready_source, session, vendor
from meter import children, delta, fds, gone, memory, quantiles, sample, stamp, tree, usage

CLI = Path("/opt/homebrew/Caskroom/aerospace/0.22.1-Beta/AeroSpace-v0.22.1-Beta/bin/aerospace")
PIN = "6e3ca3e32f42156e5a47aa18356e77f4023075fa69fe5cc51e6e4b68f2853406"
MS = 1_000_000


def reference():
    assert CLI.resolve() == CLI and hashlib.sha256(CLI.read_bytes()).hexdigest() == PIN

    def read(*args):
        return sub.run([CLI, *args], capture_output=True, check=True, timeout=2, stdin=sub.DEVNULL).stdout

    assert b"AeroSpace.app server version: 0.22.1-Beta" in read("--version")
    monitors = json.loads(read("list-monitors", "--json", "--format", "%{monitor-id} %{monitor-is-main}"))
    spaces = json.loads(read("list-workspaces", "--all", "--json", "--format",
                            "%{workspace} %{monitor-id} %{workspace-is-visible} %{workspace-is-focused}"))
    windows = json.loads(read("list-windows", "--all", "--json", "--format",
                             "%{window-id-native} %{workspace} %{monitor-id}"))
    graph = {str(s["workspace"]): (s["monitor-id"], s["workspace-is-visible"], s["workspace-is-focused"])
             for s in spaces}
    assert len(graph) == len(spaces) and set(map(str, range(1, 21))) <= set(graph)
    assert len({w["window-id-native"] for w in windows}) == len(windows)
    assert all(w["monitor-id"] == graph[str(w["workspace"])][0] for w in windows)
    return {m["monitor-id"]: m["monitor-is-main"] for m in monitors}, graph, Counter(
        str(w["workspace"]) for w in windows)


def desktop_identity():
    paths = [Path.home() / ".config" / x for x in ("aerospace/aerospace.toml",
                                                   "karabiner/karabiner.json", "sketchybar/sketchybarrc")]
    configs = [hashlib.sha256(p.read_bytes()).digest() if p.is_file() else None for p in paths]
    bar = sub.run(["/usr/bin/pgrep", "-x", "sketchybar"], capture_output=True, timeout=2)
    bar_ids = [int(x) for x in bar.stdout.splitlines()]
    wm = vendor()
    assert len(wm) == len(bar_ids) == 1 and all(configs)
    return [(p, stamp(p)) for p in wm+bar_ids], configs


def parity(binary):
    for _ in range(4):
        before = reference()
        r = query(binary, "snapshot", "--fresh")
        after = reference()
        if before == after and r.get("quality") == "verified":
            break
    else:
        raise AssertionError("could not bracket a verified, stable read")
    assert r["origin"] == "finite"
    main, spaces, windows = after
    rows = {a["id"]: a for a in r["workspaces"]}
    assert len(rows) == len(spaces) and len(r["displays"]) == len(main)
    assert sum(a["occupied"] for a in rows.values()) == len(r["windows"]) == sum(windows.values())
    mapping = {}
    for i in range(1, 21):
        key = f"owner.{i}"
        row = rows[key]
        assigned, visible, focus = spaces[str(i)]
        mapping.setdefault(assigned, row["display"])
        assert row["kind"] == "owner" and row["display"] == mapping[assigned]
        assert row["visible"] == visible and focus == (r.get("focus") == key)
        assert row["occupied"] == windows[str(i)]
    assert len(set(mapping.values())) == len(mapping)
    for screen in r["displays"]:
        for monitor, alias in mapping.items():
            if screen["id"] == alias:
                assert screen["main"] == main[monitor]
    assert len({w["generation"] for w in r["windows"]}) == len(r["windows"])
    assert r["coverage"]["expectedOwnerSlots"] == 20
    emit("bracket", owners=20, topologyCount=len(main), bankDisposition=[b["state"] for b in r["banks"]],
         coverage=len(r["coverage"]["verifiedFacets"]), assignment="match", focus="match",
         visibility="match", occupancy="match", windows="unique")


def batch(binary, *requests, ok=True):
    data = b"".join(json.dumps(r).encode()+b"\n" for r in requests)
    p = sub.run([binary, "batch", "--json"], input=data, capture_output=True, timeout=15)
    assert (p.returncode == 0) == ok
    return [json.loads(v) for v in p.stdout.splitlines()]


def smoke(binary):
    parity(binary)
    assert query(binary, "watch", ok=False)["error"] == "noSession"
    assert batch(binary, ["status"], ok=False)[0]["error"] == "noSession"
    assert query(binary, "move", "right", ok=False)["error"] == "unsupported"
    with session(binary) as p:
        seed = ready_source(binary)
        assert query(binary, "observe", ok=False)["error"] == "alreadyRunning"
        for name in ("capabilities", "status", "snapshot", "health", "explain"):
            r = query(binary, name)
            assert r["origin"] == "cached" and r["session"] == seed["session"]
            plain = sub.run([binary, name], check=True, capture_output=True, timeout=3).stdout
            assert "Halcyon".encode() in plain
            if name == "capabilities":
                assert r["catalog"]["mutation"] is False
                assert all(a["id"].encode() in plain for a in r["catalog"]["actions"])
            elif name == "snapshot":
                assert all(w["id"].encode() in plain for w in r["workspaces"])
        results = batch(binary, ["capabilities"], ["snapshot", "--bank", "1"], ["status", "--bank", "2"],
                        ["health"], ["explain"], ["snapshot", "--fresh"])
        assert len({v["connection"] for v in results}) == 1
        assert len({v["session"] for v in results}) == 1
        assert [v["queryNumber"] for v in results] == list(range(1, 7))
        assert len(results[1]["workspaces"]) == len(results[2]["workspaces"]) == 10
        assert results[-1]["origin"] == "refreshed"
        for args in (["move", "right"], ["observe"], ["watch"], ["snapshot", "--unknown"]):
            assert batch(binary, args, ok=False)[0]["error"] == "unsupported"
        for invalid in [b'[1]\n', b'["snapshot"]', b"a"*999 + b"\n", b'{"action":"status"}\n']:
            bad = sub.run([binary, "batch", "--json"], input=invalid, capture_output=True, timeout=3)
            assert bad.returncode == 1 and "error" in json.loads(bad.stdout)
        old = query(binary, "status")["cursor"]
        stream = sub.run([binary, "watch", "--json", "--after", old, "--limit", "1", "--seconds", "4"],
                         capture_output=True, check=True, timeout=6)
        events = [json.loads(s) for s in stream.stdout.splitlines()]
        assert [e["event"] for e in events] == ["change", "end"]
        assert events[0]["quality"] == "stale" and "cursor" not in events[1]
        h = query(binary, "health")["health"]
        assert h["link"] == "hintsOnly" and h["operations"]["unresolved"] == 1
        assert len(tree(p.pid)) == 3
        emit("cli", session="shared", actions=6, batchReads=len(results), watch="change/end",
             stale="explicit", nestedWrites="rejected", providerProcesses=2)
    with session(binary, stop=signal.SIGINT):
        ready_source(binary)
        watch = sub.run([binary, "watch", "--after", old, "--limit", "1", "--json"],
                        capture_output=True, check=True, timeout=3)
        events = [json.loads(s) for s in watch.stdout.splitlines()]
        assert [e["event"] for e in events] == ["gap", "seed", "end"]
        emit("reconnect", previousCursor="gap/seed/end", unknownAttribution="externalOrUnknown")
    assert query(binary, "status")["origin"] == "finite"


def wait_for(binary, predicate, seconds=6):
    end = time.monotonic()+seconds
    while time.monotonic() < end:
        reply = query(binary, "health")
        if predicate(reply):
            return reply
        time.sleep(.05)
    raise AssertionError("condition deadline")


def own_worker(owner):
    reader, = children(owner.pid)
    assert reader > 1 and reader == os.getpgid(reader) and len(children(reader)) == 1
    assert reader not in vendor() and reader in children(owner.pid) and owner.poll() is None
    return reader, stamp(reader)


def faults(binary):
    # Only the private reader or test owner receives a signal. Never target the WM server.
    with session(binary) as p:
        seed = ready_source(binary)
        reader, birth = own_worker(p)
        owned = {pid: stamp(pid) for pid in tree(reader)}
        assert reader in children(p.pid) and stamp(reader) == birth
        os.kill(reader, signal.SIGSTOP)
        try:
            with sub.Popen([binary, "snapshot", "--fresh", "--json"], stdout=sub.PIPE,
                           stderr=sub.PIPE, stdin=sub.DEVNULL) as waiting:
                wait_for(binary, lambda r: r["health"]["slowReads"] > 0, 1.2)
                stale = []
                for _ in range(20):
                    start = time.perf_counter_ns()
                    a = query(binary, "status")
                    stale.append(time.perf_counter_ns()-start)
                    assert a["quality"] == "stale" and a["origin"] == "cached"
                    assert a["epoch"] == seed["epoch"]
                    assert all(s.get("ageNs") is not None for s in a["fieldStates"])
                data, _ = waiting.communicate(timeout=3)
                delayed = json.loads(data)
                assert delayed["quality"] == "stale" and delayed["clientNs"] < 2_000*MS
                assert max(stale) < 250*MS
            recovered = wait_for(binary, lambda r: r["epoch"] > seed["epoch"] and r["quality"] == "verified")
            gone(owned)
            emit("suspendedWorker", cachedCliMs=quantiles(stale, MS), freshMs=delayed["clientNs"]/MS,
                 recovery="verified", oldTreeExited=len(owned))
        finally:
            if p.poll() is None and reader in children(p.pid) and stamp(reader) == birth:
                os.kill(reader, signal.SIGCONT)
        reader, birth = own_worker(p)
        owned = {pid: stamp(pid) for pid in tree(reader)}
        assert reader in children(p.pid) and stamp(reader) == birth
        os.kill(reader, signal.SIGKILL)
        h = wait_for(binary, lambda r: r["epoch"] > recovered["epoch"] and r["quality"] == "verified")
        gone(owned)
        assert h["health"]["sourceGaps"] == 2
        emit("killedWorker", oldTreeExited=len(owned), epoch=h["epoch"], sourceGaps=h["health"]["sourceGaps"])
    with session(binary, stop=signal.SIGKILL, case="killedOwner"):
        ready_source(binary)
    assert query(binary, "status")["origin"] == "finite"
    with session(binary, stop=signal.SIGHUP, case="hangup"):
        ready_source(binary)
    emit("staleEndpoint", oneShot="recovered", newSession="verified")


def child_cpu():
    r = resource.getrusage(resource.RUSAGE_CHILDREN)
    return r.ru_utime + r.ru_stime


def latencies(binary):
    for _ in range(2):
        query(binary, "health")
    cold = []
    quality = Counter()
    children_before = child_cpu()
    for _ in range(30):
        start = time.perf_counter_ns()
        r = query(binary, "health")
        cold.append((time.perf_counter_ns()-start, r["refreshNs"], r["health"]["cost"]["providerNs"]))
        assert r["origin"] == "finite"
        quality[r["quality"]] += 1
    emit("cold", cliMs=quantiles([x[0] for x in cold], MS), refreshMs=quantiles([x[1] for x in cold], MS),
         providerMs=quantiles([x[2] for x in cold], MS), quality=quality, tasksCpuS=round(child_cpu()-children_before, 6))
    assert all(a[0] < 2_000*MS for a in cold)
    assert quality["verified"] > 0
    with session(binary) as p:
        ready_source(binary)
        for _ in range(10):
            query(binary, "snapshot")
        start_h = query(binary, "health")["health"]
        cohort = tree(p.pid)
        before = sample(cohort)
        start_cpu = child_cpu()
        start_clock = time.monotonic()
        rows = []
        stages = ["clientNs", "admittedNs", "authNs", "queuedNs", "servedNs"]
        labels = Counter()
        for _ in range(1_000):
            start = time.perf_counter_ns()
            r = query(binary, "snapshot")
            elapsed = time.perf_counter_ns()-start
            assert r["origin"] == "cached"
            labels[r["quality"]] += 1
            rows.append([elapsed] + [r[key] for key in stages])
        elapsed = time.monotonic()-start_clock
        cost = child_cpu()-start_cpu
        task = delta(before, sample(cohort), elapsed)
        after = query(binary, "health")["health"]
        emit("warm", completedMs={k:quantiles([r[i] for r in rows], MS)
                                  for i,k in enumerate(["invocation"] + [s[:-2] for s in stages])},
             quality=labels, tree=task, clientsCpuS=round(cost, 5), cliPerS=round(1000/elapsed, 2),
             reads=after["refreshes"]-start_h["refreshes"],
             projectionHits=after["projectionHits"]-start_h["projectionHits"])
        assert not after["operations"]["rejected"]
        actions = [["snapshot"]] * 1000
        before = time.perf_counter_ns()
        replies = batch(binary, *actions)
        total = time.perf_counter_ns()-before
        assert len(replies) == 1000 and len({r["connection"] for r in replies}) == 1
        emit("batch", count=len(replies), totalMs=total/MS, firstMs=replies[0]["clientNs"]/MS,
             quality=Counter(r["quality"] for r in replies),
             perReadMs=quantiles([r["clientNs"] for r in replies[1:]], MS),
             admissionMs=quantiles([r["admittedNs"] for r in replies[1:]], MS))
        replies = []
        for _ in range(30):
            t = time.perf_counter_ns()
            r = query(binary, "health", "--fresh")
            replies.append((time.perf_counter_ns()-t, r))
        assert all(r["origin"] == "refreshed" for t,r in replies)
        emit("fresh", cliMs=quantiles([t for t,r in replies], MS),
             refreshMs=quantiles([r["refreshNs"] for t,r in replies], MS),
             waitingMs=quantiles([r["waitingNs"] for t,r in replies], MS),
             providerMs=quantiles([r["health"]["cost"]["providerNs"] for t,r in replies], MS),
             nonProviderMs=quantiles([r["refreshNs"]-r["health"]["cost"]["providerNs"] for t,r in replies], MS),
             quality=Counter(r["quality"] for t,r in replies))


def rates(binary, seconds):
    wm = vendor()
    assert len(wm) == 1
    modes = (("absent",0), ("idle",0), ("demand",1), ("explicit",5), ("explicit",1))
    for mode, period in modes:
        with (session(binary) if mode != "absent" else contextlib.nullcontext()) as p:
            if p:
                ready_source(binary)
                time.sleep(2.1)
                h0 = query(binary,"health")["health"]
                cohort = tree(p.pid)
                assert len(cohort) == 3
                start = sample(cohort)
            app_base = sample(wm)
            cpu0 = child_cpu()
            begin = time.monotonic()
            results = Counter()
            ages = []
            if period:
                for step in range(0, seconds, period):
                    remaining = begin+step-time.monotonic()
                    if remaining > 0:
                        time.sleep(remaining)
                    r = query(binary, "status", *(["--fresh"] if mode == "explicit" else []))
                    results[r["quality"]] += 1
                    ages.extend(row["ageNs"] for row in r["fieldStates"]
                                if row["field"] == "focus" and "ageNs" in row)
            time.sleep(max(0, begin+seconds-time.monotonic()))
            elapsed = time.monotonic()-begin
            app_end = sample(wm)
            cost = child_cpu()-cpu0
            report = {}
            if p:
                task = delta(start, sample(cohort), elapsed)
                h = query(binary, "health")["health"]
                reads = h["refreshes"]-h0["refreshes"]
                report = dict(tree=task, refreshes=reads, hints=h["hints"]-h0["hints"],
                              sourceGaps=h["sourceGaps"]-h0["sourceGaps"],
                              projectionBuilds=h["projectionBuilds"]-h0["projectionBuilds"],
                              quality=results, focusAgeMs=quantiles(ages, MS), cliCpuS=round(cost, 6))
                assert h["sourceGaps"] == h0["sourceGaps"]
                if not period:
                    assert reads == 0
            emit("frequency", mode=mode, period=period, vendor=delta(app_base,app_end,elapsed), **report)


def resources(binary):
    # Sample short-lived children separately from timing runs. Peak sampled sum is a lower
    # bound. The sum of per-task peaks for simultaneous tasks is also reported.
    with session(binary) as p:
        ready_source(binary)
        root = p.pid
        cli_samples = []
        aggregate = []
        heaps = []
        initial = query(binary, "health")
        baseline = fds(root)
        for _ in range(12):
            with sub.Popen([binary,"health","--fresh","--json"], stdout=sub.PIPE, stderr=sub.PIPE,
                           stdin=sub.DEVNULL) as cli:
                deadline = time.monotonic()+3
                while cli.poll() is None:
                    assert time.monotonic() < deadline
                    try:
                        cli_samples.append(usage(cli.pid)["lifetime_max_phys_footprint"])
                        aggregate.append(memory(sample(tree(root))))
                    except ProcessLookupError:
                        pass
                    time.sleep(.005)
                report = json.loads(cli.communicate(timeout=1)[0])
                assert cli.returncode == 0
                heaps.append(report["health"]["responder"]["liveHeapBytes"])
        assert fds(root) <= baseline + 1
        emit("resources", observedSamples=len(aggregate), peakSample={k:max(row[k] for row in aggregate)
             for k in aggregate[0]}, cliMaxMiB=round(max(cli_samples)/(1<<20), 4),
             liveHeapFirst=heaps[0], liveHeapLast=heaps[-1], liveHeapMax=max(heaps),
             descriptorBaseline=baseline, descriptorEnd=fds(root))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--live", action="store_true", required=True)
    parser.add_argument("--seconds", type=int, default=60)
    parser.add_argument("--binary", type=Path, default=BINARY)
    parser.add_argument("case", choices=["smoke","faults","latencies","rates","resources","all"])
    a = parser.parse_args()
    assert 10 <= a.seconds <= 180
    identity = desktop_identity()
    assert query(a.binary,"capabilities")["origin"] == "local", "another observer is running"
    try:
        for suite in [smoke, faults, latencies, resources, rates]:
            if a.case in ("all", suite.__name__):
                if suite == rates:
                    suite(a.binary, a.seconds)
                else:
                    suite(a.binary)
    finally:
        assert desktop_identity() == identity, "desktop process or config changed independently"
        reference()
        emit("independence", originalWM="responsive", originalBar="running", configBytes="unchanged")
