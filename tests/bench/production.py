"""Opt-in, read-only production checks. Stop and fault only our own processes.

All fixture outputs, samples and transcripts stay in memory. Reports contain only
aggregate measurements, fixed domain labels and test outcomes.
"""
import argparse
import contextlib
import ctypes
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import resource
import select
import signal
import subprocess as sub
import sys
import time

from live import BINARY, accountable, emit, query, ready, ready_source, session, vendor
from meter import children, delta, fds, gone, lib, memory, quantiles, sample, stamp, tree, usage

CLI = Path("/opt/homebrew/Caskroom/aerospace/0.22.1-Beta/AeroSpace-v0.22.1-Beta/bin/aerospace")
PIN = "6e3ca3e32f42156e5a47aa18356e77f4023075fa69fe5cc51e6e4b68f2853406"
MS = 1_000_000


def independent_version():
    assert CLI.resolve() == CLI and hashlib.sha256(CLI.read_bytes()).hexdigest() == PIN
    result = sub.run([CLI, "--version"], capture_output=True, check=True, timeout=2, stdin=sub.DEVNULL)
    assert b"AeroSpace.app server version: 0.22.1-Beta" in result.stdout


def rail_spaces(text, displays, order):
    # The publication identifies a one-based screen position, never a CG token.
    assert 0 < len(order) == len(displays) < 64 and 0 not in order and set(order) == set(displays)
    assert [token for token, fields in displays.items() if fields[0]] == [order[0]]
    spaces = {}
    for row in text.splitlines():
        label, screen, visible, focused = row.split("\t")
        assert screen.isascii() and screen.isdecimal() and 1 <= int(screen) <= len(order)
        assert label not in spaces and visible in ("true", "false") and focused in ("true", "false")
        spaces[label] = (order[int(screen)-1], visible == "true", focused == "true")
    assert set(map(str, range(1, 21))) <= set(spaces)
    return spaces


def watcher_spaces(text, event, displays, order, owners):
    # Compare the numeric watcher publication with a separate native read.
    # Never infer a verified window inventory or an empty display's visibility.
    header, *rows = text.splitlines()
    name, tick = header.split("\t")
    assert name == "rail-v1" and tick.isdecimal() and owners
    ordinal = [i for i, token in enumerate(order, 1) if displays[token][1]]
    assert len(ordinal) <= 1
    first = (ordinal or [1])[0]
    numbers = set(map(str, range(1, 21)))
    state, counts, seen = {}, Counter(), set()
    homes = {0: first}
    for row in rows:
        label, screen, visible, focused, native, pid = row.split("\t")
        if label == "other":
            label += f".{screen}.{visible}"
        assert state.setdefault(label, (screen, visible, focused)) == (screen, visible, focused)
        assert native.isdecimal() and int(native) not in seen and int(pid) > 0
        seen.add(int(native))
        if label in numbers:
            assert homes.setdefault((int(label)-1)//10, int(screen)) == int(screen)
            if owners.get(int(native)) == int(pid):
                counts[label] += 1
    if 1 not in homes:
        assert len(order) == 1 or (len(order) == 2 and first == 1)
        homes[1] = len(order)
    empty = numbers - state.keys()
    for k in empty:
        state[k] = str(homes[(int(k)-1)//10]), "false", "false"
    if event:
        at, k = event.strip().split("\t")
        newer = int(at) > int(tick)
        if k in numbers:
            target = state[k][0]
            unobserved = k in empty and not any((s == target and v == "true") or f == "true"
                                                for s, v, f in state.values())
            if newer or unobserved:
                for label, (s, v, _) in state.items():
                    state[label] = (s, "false" if s == target else v, "false")
                state[k] = target, "true", "true"
    spaces = rail_spaces("".join(f"{k}\t{s}\t{v}\t{f}\n" for k, (s, v, f) in state.items()), displays, order)
    known = [s for s, visible, _ in spaces.values() if visible]
    assert len(known) == len(set(known)) and sum(f for _, _, f in spaces.values()) <= 1
    return {k: (s, v if s in known else None, f) for k, (s, v, f) in spaces.items()}, counts


def reference():
    # Independent read of the existing rail's publications and CoreGraphics.
    # No live command to refresh them. They cannot prove underlying WM truth.
    import ctypes as ct

    class Rect(ct.Structure):
        _fields_ = [(name, ct.c_double) for name in ("x", "y", "width", "height")]

    cg = ct.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    cg.CGDisplayBounds.restype = Rect
    ids, n = (ct.c_uint32 * 64)(), ct.c_uint32()
    assert cg.CGGetActiveDisplayList(64, ids, ct.byref(n)) == 0 and 0 < n.value < 64
    displays = {}
    for token in ids[:n.value]:
        assert not cg.CGDisplayIsInMirrorSet(token)
        rect = cg.CGDisplayBounds(token)
        displays[token] = (bool(cg.CGDisplayIsMain(token)), bool(cg.CGDisplayIsBuiltin(token)),
                           rect.x, rect.y, rect.width, rect.height)
    folder = sub.check_output(["/usr/bin/getconf", "DARWIN_USER_TEMP_DIR"], text=True, timeout=3).strip()
    rail = Path(folder) / f"aerospace-rail-{os.getuid()}"
    assert not rail.is_symlink() and rail.is_dir() and rail.stat().st_uid == os.getuid()
    assert rail.stat().st_mode & 0o777 == 0o700

    def read(name):
        with os.fdopen(os.open(rail / name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
            info = os.fstat(f.fileno())
            assert info.st_uid == os.getuid() and info.st_mode & 0o177777 == 0o100600 and info.st_nlink == 1
            data = f.read((1 << 20) + 1)
            assert len(data) == info.st_size <= 1 << 20
            if name == "focus.tsv":
                us = int(data.split(b"\t", 1)[0])
                age = time.clock_gettime_ns(time.CLOCK_MONOTONIC) - us * 1000
                if not (0 <= age < 21_000_000_000 and 0 <= time.time_ns() - info.st_mtime_ns < 21_000_000_000):
                    return None
            return data.decode("ascii")
    # Independent of the Halcyon executable. Outside measured requests. Do not
    # infer screen order from an unordered Core Graphics dictionary.
    probe = Path(__file__).with_name("ScreenOrder.swift")
    raw = sub.check_output(["/usr/bin/xcrun", "swift", probe, "--live", "--owners"],
                           text=True, timeout=30, stdin=sub.DEVNULL)
    order, owners = [], {}
    for line in raw.splitlines():
        pair = [int(i) for i in line.split()]
        if len(pair) == 1:
            order.append(pair[0])
        else:
            window, pid = pair
            assert window not in owners
            owners[window] = pid
    try:
        hint = read("focus.tsv")
    except FileNotFoundError:
        hint = None
    spaces, counts = watcher_spaces(read("windows.tsv"), hint, displays, order, owners)
    return displays, spaces, counts


def desktop_identity():
    paths = [Path.home() / ".config" / x for x in ("aerospace/aerospace.toml",
                                                   "karabiner/karabiner.json")]
    paths.append(Path.home() / "Library/LaunchAgents/io.halcyon.bar.plist")
    configs = [hashlib.sha256(p.read_bytes()).digest() if p.is_file() else None for p in paths]
    bar = sub.run(["/usr/bin/pgrep", "-x", "-U", str(os.getuid()), "halcyon-bar"], capture_output=True, timeout=2)
    bar_ids = [int(x) for x in bar.stdout.splitlines()]
    wm = vendor()
    assert len(wm) == 1 and len(bar_ids) == 2 and all(configs)
    return [(p, stamp(p)) for p in wm + sorted(bar_ids)], configs


def parity(binary):
    for _ in range(6):
        before = reference()
        r = query(binary, "snapshot", "--fresh")
        after = reference()
        if before == after and r.get("quality") in ("partial","stale") and r.get("workspaces"):
            break
    else:
        raise AssertionError("could not bracket stable passive evidence")
    assert r["origin"] == "finite"
    screens, spaces, counts = after
    rows = {a["id"]: a for a in r["workspaces"]}
    assert len(rows) == len(spaces) and len(r["displays"]) == len(screens)
    assert "windows" not in r and not r["coverage"]["completeMembership"]
    assert r["coverage"]["windowUniverse"] == "focusHintOnly"
    assert len(r.get("reportedWindows", [])) <= 1
    base = {}
    for i in range(1, 21):
        key = f"owner.{i}"
        row = rows[key]
        assigned, visible, focus = spaces[str(i)]
        base.setdefault(assigned, row["display"])
        assert row["kind"] == "owner" and row["display"] == base[assigned]
        assert row.get("visible") == visible and focus == (r.get("focus") == key)
        assert row["reportedOccupied"] == counts[str(i)] and "occupied" not in row
    assert len(set(base.values())) == len(base)
    fields = ("main","builtIn","x","y","width","height")
    projected = {s["id"]: tuple(s[k] for k in fields) for s in r["displays"]}
    assert sorted(screens.values()) == sorted(projected.values())
    for token, key in base.items():
        assert projected[key] == screens[token]
    assert r["coverage"]["expectedOwnerSlots"] == 20
    emit("bracket", owners=20, topologyCount=len(screens), bankDisposition=[b["state"] for b in r["banks"]],
         coverage=len(r["coverage"]["verifiedFacets"]), assignment="publicationMatch",
         focus="publicationMatch", visibility="publicationMatch",
         ownerVisibilityUnknown=sum(row.get("visible") is None for row in rows.values() if row["kind"] == "owner"),
         occupancy="reportedCountsMatch",
         windows="incomplete", completeMembership=False)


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
        assert events[0]["quality"] in ("stale", "partial", "conflicting") and "cursor" not in events[1]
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
                    assert a["quality"] != "verified" and a["origin"] == "cached"
                    assert any(s["quality"] == "stale" for s in a["fieldStates"])
                    assert a["epoch"] == seed["epoch"]
                    assert all(s.get("ageNs") is not None for s in a["fieldStates"]
                               if "reportRevision" in s or "lastGoodRevision" in s)
                data, _ = waiting.communicate(timeout=3)
                delayed = json.loads(data)
                assert delayed["quality"] != "verified" and delayed["clientNs"] < 2_000*MS
                assert max(stale) < 250*MS
            recovered = wait_for(binary, lambda r: r["epoch"] > seed["epoch"] and ready(r))
            gone(owned)
            emit("suspendedWorker", cachedCliMs=quantiles(stale, MS), freshMs=delayed["clientNs"]/MS,
                 recovery="passive", oldTreeExited=len(owned))
        finally:
            if p.poll() is None and reader in children(p.pid) and stamp(reader) == birth:
                os.kill(reader, signal.SIGCONT)
        reader, birth = own_worker(p)
        owned = {pid: stamp(pid) for pid in tree(reader)}
        assert reader in children(p.pid) and stamp(reader) == birth
        os.kill(reader, signal.SIGKILL)
        h = wait_for(binary, lambda r: r["epoch"] > recovered["epoch"] and ready(r))
        gone(owned)
        assert h["health"]["sourceGaps"] == 2
        emit("killedWorker", oldTreeExited=len(owned), epoch=h["epoch"], sourceGaps=h["health"]["sourceGaps"])
    with session(binary, stop=signal.SIGKILL, case="killedOwner"):
        ready_source(binary)
    assert query(binary, "status")["origin"] == "finite"
    with session(binary, stop=signal.SIGHUP, case="hangup"):
        ready_source(binary)
    emit("staleEndpoint", oneShot="recovered", newSession="passive")


def record(pipe, timeout=4):
    assert select.select([pipe], [], [], timeout)[0], "lifecycle response deadline"
    line = pipe.readline()
    assert line, "lifecycle response missing"
    return json.loads(line)


def audit_launches(owner, binary):
    # Inspect only registered descendants. Keep process arguments in memory,
    # reduce them to a fixed comparison and discard. No environment capture.
    def matches(parent, pid, expected):
        try:
            born = stamp(pid)
            if pid not in children(parent):
                return False
            observed = sub.run(["/bin/ps", "-ww", "-p", str(pid), "-o", "command="],
                               stdin=sub.DEVNULL, capture_output=True, timeout=2)
            if stamp(pid) != born or pid not in children(parent) or observed.returncode:
                return False
            # macOS may spell the same directory /var or /private/var.
            # Normalize only argv[0]. Keep the argument tail exact.
            suffix = os.fsencode(" " + " ".join(expected[1:]))
            line = observed.stdout.rstrip(b"\n")
            if not line.endswith(suffix):
                return False
            application = Path(os.fsdecode(line[:-len(suffix)]))
            return application.is_absolute() and application.resolve(strict=True) == expected[0].resolve(strict=True)
        except ProcessLookupError:
            return False

    profile = json.loads((Path(__file__).resolve().parents[1]/"fixtures/aerospace-read-profile.json").read_text())
    worker, birth = own_worker(owner)
    assert matches(owner.pid, worker, [binary.resolve(), "--observation-worker"])
    subscriber, = children(worker)
    assert matches(worker, subscriber, [CLI, *profile["hints"]])
    seen = 0
    for _ in range(4):
        with sub.Popen([binary, "health", "--fresh", "--json"], stdin=sub.DEVNULL,
                       stdout=sub.PIPE, stderr=sub.DEVNULL) as check:
            until = time.monotonic() + 3
            while check.poll() is None and time.monotonic() < until:
                group = children(worker)
                assert len(group) <= 2 and subscriber in group
                if len(group) == 2:
                    version, = set(group) - {subscriber}
                    if matches(worker, version, [CLI, *profile["version"]]):
                        seen += 1
                        break
                time.sleep(.002)
            output, _ = check.communicate(timeout=3)
            assert check.returncode == 0 and json.loads(output)["origin"] == "refreshed"
        assert stamp(worker) == birth
    # Sampling may miss the very short version process. Never infer an
    # observed argument match from the static allowlist.
    emit("launchSample", worker=True, subscription=True, checkedRefreshes=4, sampledVersions=seen)


def ownership(binary):
    # The wrapper disappears without forwarding a signal. Its child has the same
    # output pipe, which stays open for the final health summary after reparenting.
    parent = """
import os, subprocess, sys
subprocess.Popen([sys.argv[1], 'observe', '--json'], stdin=subprocess.DEVNULL)
sys.stdin.buffer.read(1)
os._exit(0)
"""
    wrapper = sub.Popen([sys.executable, "-I", "-c", parent, binary],
                        stdout=sub.PIPE, stdin=sub.PIPE, stderr=sub.DEVNULL, bufsize=0)
    try:
        assert record(wrapper.stdout)["session"] == "ready"
        ready_source(binary)
        owner, = children(wrapper.pid)
        owned = {pid: stamp(pid) for pid in tree(owner)}
        assert len(owned) == 3
        start = time.monotonic()
        wrapper.stdin.close()
        assert wrapper.wait(timeout=3) == 0
        summary = record(wrapper.stdout)
        assert summary["session"] == "stopped"
        health = summary["health"]
        accountable(health["operations"], True)
        assert health["bufferedBytes"] == health["connections"] == health["watches"] == 0
        gone(owned)
        emit("parentExit", retired=len(owned), cleanupMs=round((time.monotonic()-start)*1000, 3),
             totals=health["operations"])
    finally:
        wrapper.stdin.close()
        wrapper.wait(timeout=3)
        wrapper.stdout.close()

    contenders = []
    try:
        for _ in range(12):
            contenders.append(sub.Popen([binary, "observe", "--json"], stdin=sub.DEVNULL,
                                        stdout=sub.PIPE, stderr=sub.DEVNULL, bufsize=0))
        answers = [record(p.stdout) for p in contenders]
        winners = [p for p, a in zip(contenders, answers) if a.get("session") == "ready"]
        assert len(winners) == 1 and sum(a.get("error") == "alreadyRunning" for a in answers) == 11
        owner, = winners
        for p in contenders:
            if p != owner:
                assert p.wait(timeout=2) == 1
        ready_source(binary)
        audit_launches(owner, binary)
        owned = {pid: stamp(pid) for pid in tree(owner.pid)}
        assert len(owned) == 3
        owner.terminate()
        summary = record(owner.stdout)
        assert owner.wait(timeout=3) == 0 and summary["session"] == "stopped"
        gone(owned)
        accountable(summary["health"]["operations"], True)
        emit("election", contenders=len(contenders), observers=1, rejectedOwners=11,
             retired=len(owned), totals=summary["health"]["operations"])
    finally:
        for p in contenders:
            if p.poll() is None:
                p.terminate()
            p.communicate(timeout=4)

    # Simultaneous one-shots may each be the sole reader in turn or fail closed
    # while the lock is held. No release of that lock on behalf of another PID.
    group = []
    results = Counter()
    try:
        for _ in range(12):
            group.append(sub.Popen([binary, "health", "--json"], stdin=sub.DEVNULL,
                                   stdout=sub.PIPE, stderr=sub.DEVNULL))
        for p in group:
            data, _ = p.communicate(timeout=4)
            r = json.loads(data)
            if p.returncode == 0:
                assert r["origin"] == "finite" and not r["coverage"]["completeMembership"]
                results["finite"] += 1
            else:
                assert p.returncode == 1 and r["error"] == "busy"
                results["busy"] += 1
        assert results["finite"] and sum(results.values()) == len(group)
        assert query(binary, "watch", ok=False)["error"] == "noSession"
        emit("finiteRace", attempts=len(group), outcomes=dict(results), collector="absent")
    finally:
        for p in group:
            p.communicate(timeout=4)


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
    assert quality["partial"] + quality["stale"] > 0 and quality["verified"] == 0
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


def watched(binary, seconds):
    # Passive natural traffic only. Do not synthesize changes on the desktop.
    wm = vendor()
    assert len(wm) == 1
    lib.clock_gettime_nsec_np.restype = ctypes.c_uint64
    with session(binary) as p:
        ready_source(binary)
        h0 = query(binary, "health")["health"]
        cohort = tree(p.pid)
        assert len(cohort) == 3
        before = sample(cohort)
        app = sample(wm)
        cpu = child_cpu()
        events, latency = Counter(), []
        revision = None
        buffer = b""
        start = time.monotonic()
        with sub.Popen([binary, "watch", "--seconds", str(seconds), "--limit", "1000", "--json"],
                       stdin=sub.DEVNULL, stdout=sub.PIPE, stderr=sub.DEVNULL, bufsize=0) as stream:
            deadline = start + seconds + 5
            try:
                while True:
                    assert select.select([stream.stdout], [], [], max(0, deadline-time.monotonic()))[0]
                    chunk = os.read(stream.stdout.fileno(), 65536)
                    if not chunk:
                        break
                    buffer += chunk
                    while b"\n" in buffer:
                        raw, buffer = buffer.split(b"\n", 1)
                        event = json.loads(raw)
                        kind = event["event"]
                        events[kind] += 1
                        if kind == "seed":
                            assert revision is None and not event["coverage"]["completeMembership"]
                            revision = event["revision"]
                        elif kind == "change":
                            assert event["revision"] == revision + 1
                            revision = event["revision"]
                            latency.append(lib.clock_gettime_nsec_np(6) - event["publishedNs"])
                        else:
                            assert kind == "end" and "cursor" not in event
                    assert len(buffer) <= 256*1024
                assert stream.wait(timeout=3) == 0 and not buffer
            finally:
                if stream.poll() is None:
                    stream.terminate()
        elapsed = time.monotonic()-start
        cpu = child_cpu()-cpu
        app_end = sample(wm)
        cost = delta(before,sample(cohort),elapsed)
        assert tree(p.pid) == cohort
        h = query(binary,"health")["health"]
        emit("passiveStream", seconds=seconds, tree=cost, cliCpuS=round(cpu,6), events=dict(events),
             hints=h["hints"]-h0["hints"], refreshes=h["refreshes"]-h0["refreshes"],
             sourceGaps=h["sourceGaps"]-h0["sourceGaps"], clientGaps=h["clientGaps"]-h0["clientGaps"],
             decodedMs=quantiles(latency,MS), vendor=delta(app, app_end, elapsed))
        assert events["seed"] == events["end"] == 1 and h["watches"] == 0
        assert h["sourceGaps"] == h0["sourceGaps"] and h["clientGaps"] == h0["clientGaps"]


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
    if not __debug__:
        raise RuntimeError("qualification requires assertions")
    parser = argparse.ArgumentParser()
    parser.add_argument("--live", action="store_true", required=True)
    parser.add_argument("--seconds", type=int, default=60)
    parser.add_argument("--binary", type=Path, default=BINARY)
    parser.add_argument("case", choices=["parity", "smoke","faults","ownership","latencies","rates","watched","resources","all"])
    a = parser.parse_args()
    assert 10 <= a.seconds <= 180
    identity = desktop_identity()
    cap = query(a.binary,"capabilities")
    assert cap["origin"] == "local" and cap["catalog"]["observation"] == "passive only"
    independent_version()
    try:
        if a.case == "parity":
            parity(a.binary)
        for suite in [smoke, faults, ownership, latencies, resources, rates, watched]:
            if a.case in ("all", suite.__name__):
                if suite in (rates, watched):
                    suite(a.binary, a.seconds)
                else:
                    suite(a.binary)
    finally:
        assert desktop_identity() == identity, "desktop process or config changed independently"
        independent_version()
        emit("independence", originalWM="responsive", originalBar="running", configBytes="unchanged")
