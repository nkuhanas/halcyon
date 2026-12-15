"""Native qualification in an isolated namespace. Never selects the production endpoint."""
import argparse
import contextlib
import json
import os
from pathlib import Path
import select
import socket
import subprocess as sub
import sys
import time
import uuid

from live import ROOT, emit, accountable
from meter import fds, gone, memory, quantiles, sample, stamp

CHECK = ROOT / ".build/release/halcyon-check"


class Lab:
    def __init__(self, binary=CHECK, level=0):
        self.binary = binary
        self.identity = str(uuid.uuid4())
        self.level = level
        self.children = []
        self.health = None

    def command(self, *args, mode="read"):
        return [self.binary, "local", mode, self.identity, *args]

    def start(self, *args, mode="read"):
        p = sub.Popen(self.command(*args, mode=mode), stdin=sub.DEVNULL, stdout=sub.PIPE,
                      stderr=sub.PIPE, bufsize=0)
        self.children.append(p)
        return p

    @staticmethod
    def line(p, timeout=4):
        assert select.select([p.stdout], [], [], timeout)[0], "client blocked"
        data = p.stdout.readline()
        if not data:
            raise AssertionError(f"missing record, client exit {p.poll()}")
        return json.loads(data)

    def query(self, *args):
        p = self.start(*args, "--json")
        data, err = p.communicate(timeout=4)
        self.children.remove(p)
        if p.returncode:
            raise AssertionError(f"{args[0]} failed with exit {p.returncode}, {err[:80]}")
        return json.loads(data)

    def send(self, message):
        assert self.p.stdin.write(message.encode()) == len(message)

    def wait(self, predicate, timeout=4):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            reply = self.query("health")
            if predicate(reply):
                return reply
            time.sleep(.02)
        raise AssertionError("observer state deadline")

    def __enter__(self):
        self.p = sub.Popen(self.command(str(self.level), mode="host"), stdin=sub.PIPE, stdout=sub.PIPE,
                           stderr=sub.PIPE, bufsize=0)
        try:
            assert self.line(self.p)["session"] == "ready"
            self.folder, = Path("/private/tmp").glob("halcyon.*." + self.identity)
            assert self.folder.stat().st_mode & 0o777 == 0o700
            self.endpoint = self.folder / "observer"
            self.pid = self.p.pid
            self.initial = self.wait(lambda a: a["quality"] == "verified")
            return self
        except BaseException:
            self.__exit__(*sys.exc_info())
            raise

    def __exit__(self, *exc):
        for c in self.children:
            if c.poll() is None:
                c.terminate()
            c.communicate(timeout=3)
        self.children.clear()
        if self.p.poll() is None:
            self.send("q")
        try:
            out, err = self.p.communicate(timeout=5)
        except sub.TimeoutExpired:
            self.p.kill()
            self.p.wait(timeout=3)
            raise
        if hasattr(self, "folder"):
            assert not self.endpoint.exists()
            self.folder.rmdir()
        if self.p.returncode:
            raise AssertionError(f"host exit {self.p.returncode} {err[:128]}")
        self.health = json.loads(out)["health"]
        accountable(self.health["operations"], True)
        assert self.health["bufferedBytes"] == self.health["watches"] == self.health["connections"] == 0


def forged_server(binary, folder):
    # The client must authenticate the accepting binary before sending its request.
    folder.mkdir(mode=0o700)
    endpoint = folder / "observer"
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as server:
            server.bind(str(endpoint))
            server.settimeout(2)
            server.listen(1)
            identity = folder.name.rsplit(".", 1)[-1]
            with sub.Popen([binary, "local", "read", identity, "snapshot", "--json"],
                           stdin=sub.DEVNULL, stdout=sub.PIPE, stderr=sub.PIPE) as client:
                sock, _ = server.accept()
                with sock:
                    sock.settimeout(3)
                    assert sock.recv(16) == b"", "client sent data before validating peer"
                out, err = client.communicate(timeout=3)
                assert not out and client.returncode == 1 and b"unauthorized" in err
        endpoint.unlink()
        endpoint.symlink_to("must-not-follow")
        out = sub.run([binary, "local", "read", identity, "status", "--json"],
                      capture_output=True, timeout=3)
        assert out.returncode == 1 and b"unauthorized" in out.stderr and endpoint.is_symlink()
        endpoint.unlink()
        folder.chmod(0o755)
        out = sub.run([binary, "local", "host", identity, "0"], input=b"q", capture_output=True, timeout=3)
        assert out.returncode == 1 and b"unauthorized" in out.stderr
    finally:
        if endpoint.is_socket() or endpoint.is_symlink():
            endpoint.unlink()
        folder.rmdir()


def authority(binary):
    with Lab(binary) as lab:
        duplicate = sub.run(lab.command("0", mode="host"), stdin=sub.DEVNULL, capture_output=True, timeout=4)
        assert duplicate.returncode == 1 and b"busy" in duplicate.stderr
        # Same login but a different executable. It must receive no data.
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(2)
            client.connect(str(lab.endpoint))
            try:
                response = client.recv(64)
            except ConnectionResetError:
                response = b""
            assert not response
        for mode in ("malformed", "trickle"):
            p = lab.start("status", mode=mode)
            assert p.wait(timeout=3) == 0
        r = lab.query("health")
        h = r["health"]
        assert h["rejectedPeers"] == h["malformedClients"] == h["timedOutClients"] == 1
        assert h["operations"]["offered"] == 2
        assert h["watches"] == 0 and not h["sourceGaps"]
        emit("authority", rejectedPeers=h["rejectedPeers"], rejectedFrames=h["malformedClients"],
             truncatedClients=h["timedOutClients"], duplicate="busy")
    forged_server(binary, lab.folder)
    emit("spoof", clientSentBytes=0, symlink="refused", wrongMode="refused")


def projection(binary):
    with Lab(binary) as lab:
        snap = lab.query("snapshot")
        bank = lab.query("snapshot", "--bank", "1")
        assert len(snap["workspaces"]) == 20 and len(bank["workspaces"]) == 10
        ids = {r["id"] for r in bank["workspaces"]}
        assert set(w["workspace"] for w in bank["windows"]) <= ids
        assert bank["coverage"]["expectedOwnerSlots"] == 10
        other = lab.query("snapshot", "--bank", "2")
        assert set(r["id"] for r in other["workspaces"]).isdisjoint(ids)
        assert len(other["windows"]) + len(bank["windows"]) == len(snap["windows"])
        old_age = bank["fieldStates"][0]["ageNs"]
        again = lab.query("snapshot", "--bank", "1")
        assert again["fieldStates"][0]["ageNs"] > old_age
        assert again["windows"] == bank["windows"] and again["revision"] == bank["revision"]
        status = lab.query("status", "--bank", "1")
        assert "windows" not in status and status["workspaces"] == bank["workspaces"]
        newer = lab.query("snapshot", "--bank", "1", "--fresh")
        assert newer["windows"] != bank["windows"] and newer["revision"] > bank["revision"]
        h = lab.query("health")["health"]
        assert h["projectionHits"] >= 1 and h["projectionBuilds"] >= 5
        assert h["responder"]["physicalBytes"] > 0 and h["responder"]["liveHeapBytes"] > 0
        emit("cache", hits=h["projectionHits"], builds=h["projectionBuilds"], bankSlots=10,
             scope="separate", age="advances")


def incidents(binary):
    with Lab(binary) as lab:
        seed = lab.query("snapshot")
        assert len(seed["workspaces"]) == 20 and len(seed["windows"]) == 30
        assert len(seed["displays"]) == 2 and all(a["state"] == "matched" for a in seed["banks"])
        # Stall on an explicit refresh. Offer multiple contenders and read cached state in the meantime.
        lab.send("s")
        fresh = [lab.start("snapshot", "--fresh", "--json") for _ in range(5)]
        lab.wait(lambda a: a.get("refreshing") and a["health"]["slowReads"] == 1)
        times = []
        for _ in range(30):
            before = time.perf_counter_ns()
            got = lab.query("status")
            times.append(time.perf_counter_ns() - before)
            assert got["origin"] == "cached" and got["quality"] == "stale"
            assert any(row.get("reason") == "providerSlow" for row in got["fieldStates"])
        assert max(times) < 250_000_000
        lab.send("u")
        replies = [lab.line(c) for c in fresh]
        assert all(c.wait(timeout=2) == 0 for c in fresh)
        assert len({r["revision"] for r in replies}) == 1
        assert all(r["quality"] == "verified" for r in replies)
        h = lab.query("health")["health"]
        assert h["refreshes"] == 2 and h["coalesced"] >= 4 and h["maxInFlight"] == 1
        emit("stalled", cliMs=quantiles(times, 1e6), admitted=5, refreshesAfterSeed=h["refreshes"]-1)
        previous = replies[-1]
        for mode, quality, reason in [("p", "partial", "unconfirmedWindow"),
                                      ("c", "conflicting", "ambiguousFocus"), ("m", "partial", "malformed")]:
            lab.send(mode)
            r = lab.query("snapshot", "--fresh")
            assert r["quality"] == quality, (mode, r["quality"])
            assert any(a.get("reason") == reason for a in r["fieldStates"])
            if mode == "m":
                states = {s["field"]: s["quality"] for s in r["fieldStates"]}
                assert states["placement"] == "stale" and states["membership"] == "partial"
            if mode == "p":
                assert r["windows"] == previous["windows"], "lost last-known"
        lab.send("b")
        r = lab.query("snapshot", "--fresh")
        assert r["quality"] == "stale"
        h = lab.wait(lambda a: a["quality"] == "verified" and a["health"]["followUps"] == 1)
        old = h["epoch"]
        lab.send("l")
        h = lab.wait(lambda a: a["epoch"] > old and a["quality"] == "verified")
        assert h["health"]["sourceGaps"] == 1
        # Keep the next read withheld through the real 1.5 s watchdog.
        lab.send("s")
        r = lab.query("health", "--fresh")
        assert r["quality"] == "stale" and r["health"]["lastFailure"] == "timeout"
        h = lab.wait(lambda a: a["epoch"] > old+1 and a["quality"] == "verified")
        assert h["health"]["sourceGaps"] == 2
        ex = lab.query("explain")
        assert ex["historyTruncated"] and len(ex["journal"]) == 16
        assert set(row["attribution"] for row in ex["journal"]) == {"runtime", "externalOrUnknown"}
        emit("incidents", sourceGaps=h["health"]["sourceGaps"], recoveredEpoch=h["epoch"],
             clientGaps=h["health"]["clientGaps"], deadlineMs=r["clientNs"]/1e6)
    assert lab.health["operations"]["unresolved"] == 0


def streams(binary):
    with Lab(binary, 2) as lab:
        seed = lab.query("snapshot")
        assert len(seed["workspaces"]) == 200 and len(seed["windows"]) == 1000
        assert len(seed["displays"]) == 16
        baseline = fds(lab.pid)
        old = str(uuid.uuid4()) + "/99"
        for cursor in [old, seed["session"] + "/99"]:
            w = lab.start("watch", "--after", cursor, "--limit", "1", "--json")
            events = [lab.line(w) for _ in range(3)]
            assert [r["event"] for r in events] == ["gap", "seed", "end"]
            assert "cursor" not in events[0] and "cursor" not in events[2]
            assert w.wait(timeout=2) == 0
        w = lab.start("watch", "--json", "--seconds", "30", "--limit", "1000")
        assert lab.line(w)["event"] == "seed"
        blocked = lab.start("watch", "--limit", "1000", "--seconds", "5", mode="blocked")
        lab.wait(lambda a: a["health"]["watches"] == 2)
        for _ in range(10):
            lab.send(".")
            time.sleep(.13)
        w.terminate()
        w.wait(timeout=3)
        assert blocked.wait(timeout=5) == 0
        h = lab.wait(lambda a: a["health"]["watches"] == 0)["health"]
        assert h["clientGaps"] >= 2 and h["operations"]["cancelled"] >= 2
        assert h["timedOutClients"] >= 1, "slow reader did not reach write deadline"
        assert fds(lab.pid) <= baseline + 1
        emit("streams", gaps=h["clientGaps"], timeout=h["timedOutClients"],
             cancelled=h["operations"]["cancelled"], peakBytes=h["peakBytes"])
    assert lab.health["connections"] == 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", type=Path, default=CHECK)
    a = parser.parse_args()
    authority(a.check)
    projection(a.check)
    incidents(a.check)
    streams(a.check)
