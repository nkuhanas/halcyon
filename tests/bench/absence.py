"""Temporary read denials on our test child only. No production dependency on sandbox-exec."""
import argparse
from collections import Counter
import json
from pathlib import Path
import subprocess as sub
import time

from live import BINARY, emit, query, session
from meter import children, quantiles
from production import CLI, desktop_identity, independent_version, wait_for

# These profiles add one file-read denial to the launched process and its children.
# No changes to the provider, file modes, paths, identities, TCC, or system configuration.
SANDBOX = Path("/usr/bin/sandbox-exec")
DENY_TOOL = f'(version 1)(allow default)(deny file-read* (with no-log) (literal "{CLI}"))'
DENY_CONSOLE = '(version 1)(allow default)(deny file-read-metadata (with no-log) (literal "/dev/console"))'
DENY_RAIL = '(version 1)(allow default)(deny file-read* (with no-log) (regex #"/sketchybar-workspaces-[0-9]+(/|$)"))'


def command(profile, binary, action):
    return [SANDBOX, "-p", profile, binary, action, "--json"]


def restricted(profile, binary, action):
    start = time.perf_counter_ns()
    p = sub.run(command(profile,binary,action), stdin=sub.DEVNULL, capture_output=True, timeout=4)
    cost = time.perf_counter_ns()-start
    assert p.returncode == 0, f"restriction harness failed with exit {p.returncode}"
    result = json.loads(p.stdout)
    assert result["origin"] == "finite" and not result["coverage"]["completeMembership"]
    return result, cost


def run(binary):
    assert SANDBOX.is_file(), "this separate qualification tool is unavailable"
    assert query(binary,"capabilities")["origin"] == "local"
    # Fail closed when the client cannot establish the active console owner.
    # This is a metadata failure, not a second macOS login.
    no_context = sub.run(command(DENY_CONSOLE, binary, "capabilities"), stdin=sub.DEVNULL,
                         capture_output=True, timeout=4)
    assert no_context.returncode == 1 and json.loads(no_context.stdout)["error"] == "unauthorized"
    emit("consoleUnknown", access="unauthorized")
    durations, reasons = [], Counter()
    for _ in range(30):
        r, cost = restricted(DENY_TOOL, binary, "health")
        assert r["quality"] == "unavailable" and not r["coverage"]["verifiedFacets"]
        assert "backendVersion" not in r and not r["refreshing"]
        assert len(r["fieldStates"]) == 5 and all(
            s["quality"] == "unavailable" and not {"sampledAt","lastGoodRevision","reportRevision"} & s.keys()
            for s in r["fieldStates"])
        reason = r["health"]["lastFailure"]
        assert reason in ("absent","incompatible","unreachable")
        reasons[reason] += 1
        durations.append(cost)
    emit("coldUnavailable", cliMs=quantiles(durations,1e6), reasons=dict(reasons))
    assert max(durations) < 2_000_000_000
    with session(binary, command=command(DENY_TOOL, binary, "observe"), case="restrictedStop") as owner:
        open_state = wait_for(binary, lambda r: r["health"]["circuitOpen"], seconds=9)
        h = open_state["health"]
        assert open_state["quality"] == "unavailable" and h["link"] == "disconnected"
        assert h["attempts"] == h["sourceGaps"] == 4 and not children(owner.pid)
        time.sleep(1.25)
        cached = query(binary,"snapshot")
        assert cached["quality"] == "unavailable" and cached["origin"] == "cached"
        assert not {"windows","workspaces","reportedWindows","focus","displays"} & cached.keys()
        after = wait_for(binary, lambda r: r["health"]["circuitOpen"] and r["health"]["attempts"] > 4)
        assert not children(owner.pid) and after["quality"] == "unavailable"
        attempts = after["health"]["attempts"]
        assert attempts == 5
        emit("circuit", autoAttempts=h["attempts"], withDemand=attempts,
             helpersAfterFailure=len(children(owner.pid)), cachedMs=cached["clientNs"]/1e6)
    r, duration = restricted(DENY_RAIL, binary, "snapshot")
    assert set(r["coverage"]["verifiedFacets"]) == {"backend","topology"}
    assert r["quality"] == "partial" and not {"workspaces","windows","reportedWindows"} & r.keys()
    assert all(b["state"] == "unknown" for b in r["banks"])
    membership = next(s for s in r["fieldStates"] if s["field"] == "membership")
    assert membership["reason"] == "incompleteInventory" and "reportRevision" not in membership
    restored = query(binary,"health")
    assert restored["origin"] == "finite" and restored["backendVersion"] == "0.22.1-Beta"
    emit("railDenied", quality=r["quality"], verified=len(r["coverage"]["verifiedFacets"]),
         occupancy="unknown", cliMs=round(duration/1e6,3), normalRead="restored")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--live", action="store_true", required=True)
    parser.add_argument("--binary", type=Path, default=BINARY)
    a = parser.parse_args()
    identity = desktop_identity()
    independent_version()
    try:
        run(a.binary)
    finally:
        assert identity == desktop_identity()
        independent_version()
        emit("independence", originalWM="responsive", originalBar="running", configBytes="unchanged")
