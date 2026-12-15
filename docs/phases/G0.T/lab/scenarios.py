"""Closed-world counterexamples for the gate. No network, resources, product API or real permission checks."""

from dataclasses import dataclass, replace
from itertools import permutations
import json
import os
import struct

from admission import cases
from observe import classify
from oracle import ReferenceTree, TIERS


def require(ok, detail):
    if not ok:
        raise ValueError(detail)


@dataclass(frozen=True)
class Trial:
    # Principal, epoch, display generation, window generation, attention revision and grant revision.
    ticket: tuple = ("a", 1, 4, 3, 5, 7)
    foreground: bool = False
    capture: bool = False
    capture_grant: bool = False
    provider_ready: bool = True
    activation_free: bool = True
    foreign_pixels: bool = False


def verdict(op, env):
    who, epoch, display, window, intent, grant = op.ticket
    if who != env["actor"] or grant != env["grant"] or env["now"] >= env["expiry"]:
        return "denied"
    if env["lock"] or not env["connected"]:
        return "suspended"
    if (epoch, display, window) != (env["epoch"], env["display"], env["window"]):
        return "stale"
    if not op.provider_ready:
        return "unavailable"
    if op.capture and (not op.capture_grant or op.foreign_pixels):
        return "withheld"
    if not op.foreground:
        return "apply" if op.activation_free else "requires attention"
    if env["stream"] or env["foreground"] != who:
        return "attention held"
    return "superseded" if intent != env["intent"] else "apply"


def allocations():
    base = dict(
        actor="a",
        epoch=1,
        display=4,
        window=3,
        intent=5,
        grant=7,
        now=1,
        expiry=8,
        lock=False,
        connected=True,
        stream=False,
        foreground=None,
    )
    bg = Trial()
    fg = replace(bg, foreground=True, activation_free=False)
    img = replace(bg, capture=True, capture_grant=True)
    cases = [
        (bg, {}, "apply"),
        (bg, dict(intent=6), "apply"),
        (bg, dict(stream=True), "apply"),
        (bg, dict(actor="b"), "denied"),
        (bg, dict(now=8), "denied"),
        (bg, dict(grant=8), "denied"),
        (bg, dict(lock=True), "suspended"),
        (bg, dict(connected=False), "suspended"),
        (bg, dict(window=4), "stale"),
        (bg, dict(epoch=2), "stale"),
        (bg, dict(display=5), "stale"),
        (replace(bg, provider_ready=False), {}, "unavailable"),
        (replace(bg, activation_free=False), {}, "requires attention"),
        (fg, {}, "attention held"),
        (fg, dict(foreground="a"), "apply"),
        (fg, dict(foreground="b"), "attention held"),
        (fg, dict(foreground="a", stream=True), "attention held"),
        (fg, dict(foreground="a", intent=6), "superseded"),
        (img, {}, "apply"),
        (img, dict(display=5), "stale"),
        (replace(img, capture_grant=False), {}, "withheld"),
        (replace(img, foreign_pixels=True), {}, "withheld"),
    ]
    for n, (op, patch, want) in enumerate(cases):
        got = verdict(op, base | patch)
        require(got == want, (n, got, want))

    # A pre-dispatch loss blocks the write. A post-dispatch loss makes verification uncertain.
    outcomes = {}
    for trace in permutations(["loss", "input", "dispatch", "check"]):
        if trace.index("dispatch") > trace.index("check"):
            continue
        state = base | dict(foreground="a")
        issued = False
        for action in trace:
            if action == "input":
                state["intent"] += 1
            if action == "loss":
                state["display"] += 1
            if action == "dispatch":
                issued = verdict(fg, state) == "apply"
            if action == "check":
                result = (
                    "no dispatch"
                    if not issued
                    else ("verified" if verdict(fg, state) == "apply" else "effect unknown")
                )
                outcomes[result] = outcomes.get(result, 0) + 1
                expected = (
                    "no dispatch"
                    if trace[0] != "dispatch"
                    else "verified"
                    if trace[1] == "check"
                    else "effect unknown"
                )
                require(result == expected, trace)
    # Release does not close an adopted window. An agent's capture and temp surfaces expire first.
    resources = {("a", 4, "rail"), ("a", 4, "capture"), ("human", 4, "adopted"), ("b", 8, "widget")}
    remaining = {r for r in resources if r[:2] != ("a", 4)}
    require(remaining == {("human", 4, "adopted"), ("b", 8, "widget")}, "cross-scope cleanup")
    return dict(examples=len(cases), races=outcomes, remaining=len(remaining))


def geometry():
    results = []
    for n, *_ in TIERS:
        for deep in [False, True]:
            tree = ReferenceTree(n, deep)
            for tick in range(13):
                tree.move(tick)
            collapsed = 0
            seen = []
            total = 0
            pending = [tree.root]
            while pending:
                node = pending.pop()
                if node in tree.branch:
                    a, b, _ = tree.branch[node]
                    if all(tree.box[k][2] >= 160 and tree.box[k][3] >= 90 for k in [a, b]):
                        pending.extend([a, b])
                        continue
                    collapsed += 1
                # A too-small split becomes a single stack with the entire subtree still addressable.
                _, _, w, h = tree.box[node]
                require(w >= 160 and h >= 90, "unusable target")
                total += w * h
                stack = [node]
                while stack:
                    i = stack.pop()
                    if i in tree.branch:
                        stack.extend(tree.branch[i][:2])
                    else:
                        seen.append(i)
            require(total == 3840 * 2160 and sorted(seen) == list(range(n)), "lost leaf or area")
            zero = sum(min(tree.box[i][2:]) == 0 for i in range(n))
            results.append(dict(windows=n, deep=deep, zeroArea=zero, stacks=collapsed))
    return results


def framing():
    # Toy length / stream / sequence. An isolated pipe exercises split reads and EOF.
    # No SSH, authentication or naming contract is implemented here.
    h = struct.Struct(">IBI")
    payload = b'{"intent":"inspect","label":"not authority"}'

    def decode(data):
        r, w = os.pipe()
        try:
            require(os.write(w, data) == len(data), "fixture write")
        finally:
            os.close(w)
        frames = []
        expected = 0
        state = "ok"
        carry = b""
        try:
            while True:
                chunk = os.read(r, 3)
                if not chunk:
                    if carry:
                        state = "truncated"
                    break
                carry += chunk
                while len(carry) >= h.size:
                    n, stream, seq = h.unpack_from(carry)
                    if n == 0 or n > 1024 or stream not in (1, 2):
                        return "refused", frames
                    if len(carry) < h.size + n:
                        break
                    if seq != expected:
                        return "gap", frames
                    expected += 1
                    frames.append((stream, carry[h.size : h.size + n]))
                    carry = carry[h.size + n :]
        finally:
            os.close(r)
        return state, frames

    first = h.pack(len(payload), 1, 0) + payload
    second = h.pack(3, 2, 1) + b"\xff\x00\xfe"
    require(decode(first + second) == ("ok", [(1, payload), (2, b"\xff\x00\xfe")]), "binary round trip")
    invalid = [
        (first[:-1], "truncated"),
        (first[:2], "truncated"),
        (first * 2, "gap"),
        (second, "gap"),
        (h.pack(2**32 - 1, 1, 0), "refused"),
        (h.pack(0, 1, 0), "refused"),
        (h.pack(3, 5, 0) + b"abc", "refused"),
    ]
    for data, want in invalid:
        require(decode(data)[0] == want, want)
    return dict(valid=1, negative=len(invalid))


def remote():
    # Request IDs and cursors cannot be replayed into a different subject or policy generation.
    current = ("principal A", "task", 3)
    issued = (*current, 42)
    journal = {issued: "effect unknown"}
    invalid = ("principal B", "task", 3)

    def resume(key, cursor, cancel=False):
        if key[:3] != current:
            return "denied"
        if key in journal:
            return journal[key]
        if cancel:
            return "cancelled before dispatch"
        return "snapshot" if cursor < 10 or cursor > 20 else "continue"

    next_request = (*current, 43)
    checks = [
        (resume(issued, 12), "effect unknown"),
        (resume(issued, 12, True), "effect unknown"),
        (resume((*invalid, 42), 12), "denied"),
        (resume(next_request, 11, True), "cancelled before dispatch"),
        (resume(next_request, 9), "snapshot"),
        (resume(next_request, 21), "snapshot"),
        (resume(next_request, 10), "continue"),
    ]
    current = (*current[:2], 4)
    checks.append((resume(issued, 12), "denied"))
    for actual, expected in checks:
        require(actual == expected, (actual, expected))
    return len(checks)


def banks():
    owner = [str(i).encode() for i in range(1, 21)]
    checks = [
        (owner, "banks"),
        (owner[::-1], "banks"),
        (owner + [b"0"], "internal-name"),
        (owner + [b"solo20", b"0", b"solo1"], "internal-name"),
        (owner + [b"solo21"], "additional"),
        (owner + [b"0", b"agent:example"], "additional"),
        ([b"01"] + owner[1:], "missing"),
        ([b"0"] + owner[1:], "missing"),
        (owner + [b"1"], "malformed"),
        (owner + [b""], "malformed"),
    ]
    for rows, expected in checks:
        require(classify(rows) == expected, "workspace name partition")
    return len(checks)


def run():
    return dict(
        banks=banks(),
        allocation=allocations(),
        geometry=geometry(),
        framing=framing(),
        continuity=remote(),
        admission=cases(),
    )


if __name__ == "__main__":
    print(json.dumps(run(), indent=2, sort_keys=True))
