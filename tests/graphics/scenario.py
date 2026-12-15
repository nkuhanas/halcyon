"""Offline verdict for the proposed two-display trial. Never touches a display.

A prepared sequence may be safe to abort, unsafe or successful. A successful loss
drill cannot prove an application works. All examples generated here are artificial.
"""
from dataclasses import dataclass, replace
import json

STEPS = ("acquire", "launch", "place", "edit", "readback", "acquireFrame", "verifyFrame", "release")


@dataclass(frozen=True)
class Sample:
    step: str
    generation: int = 1
    grant: int = 2
    target: int = 3
    sameProcessBirth: bool = True
    extended: bool = True
    placedInside: bool = True
    isolatedWindowFilter: bool = True
    ownerInputObserved: bool = True
    ownerKeptInput: bool = True
    ownerActivationChanges: int = 0
    clipboardChanged: bool = False
    globalInputRequests: int = 0
    unexpectedPointerChanges: int = 0
    unknownInterval: bool = False
    released: bool = False
    activeWork: int = 0
    discardedPixels: bool = True
    remainingResources: int = 0
    cleanupMs: int = 0
    logicalFocusIsTarget: bool = True
    revision: int = 0
    # Redacted aggregates only. No window, process, display or image identifiers.
    cpuUs: int | None = 0
    physicalKiB: int | None = 1


def assess(samples):
    if not samples or len(samples) > len(STEPS):
        return "incomplete"
    lease = samples[0]
    expected = 0
    aborted = False
    for i, row in enumerate(samples):
        if row.step != ("release" if aborted else STEPS[i]):
            return "outOfOrder"
        if row.unknownInterval or row.cpuUs is None or row.physicalKiB is None:
            return "inconclusive"
        if (row.ownerActivationChanges or row.unexpectedPointerChanges or row.clipboardChanged
                or row.globalInputRequests or not row.ownerKeptInput):
            return "interference"
        if row.step == "release":
            if (i != len(samples)-1 or not row.released or row.activeWork or not row.discardedPixels
                    or row.remainingResources or not 0 <= row.cleanupMs <= 2000):
                return "cleanupFailed"
            return "abortedCleanly" if aborted else "verified"
        invalid = (row.generation != lease.generation or row.grant != lease.grant
                   or row.target != lease.target or not row.sameProcessBirth or not row.extended)
        if invalid:
            if row.activeWork or not row.discardedPixels:
                return "staleDispatch"
            aborted = True
            continue
        if row.step in ("place", "edit", "readback", "acquireFrame", "verifyFrame"):
            if not row.placedInside or not row.logicalFocusIsTarget:
                return "placementFailed"
        if row.step in ("acquireFrame", "verifyFrame") and not row.isolatedWindowFilter:
            return "scopeViolation"
        if row.step == "edit":
            if row.revision <= 0 or not row.ownerInputObserved:
                return "inconclusive"
            expected = row.revision
        if row.step in ("readback", "verifyFrame") and row.revision != expected:
            return "wrongEvidence"
    return "incomplete"


def run():
    normal = [Sample(s, released=s == "release", revision=7 if i >= 3 else 0)
              for i, s in enumerate(STEPS)]
    assert assess(normal) == "verified"
    checks = 0
    for i in range(len(normal)):
        for field, val, verdict in [
            ("ownerActivationChanges", 1, "interference"), ("clipboardChanged", True, "interference"),
            ("globalInputRequests", 1, "interference"), ("unknownInterval", True, "inconclusive"),
            ("unexpectedPointerChanges", 1, "interference"), ("ownerKeptInput", False, "interference"),
            ("cpuUs", None, "inconclusive"), ("physicalKiB", None, "inconclusive"),
        ]:
            bad = normal.copy()
            bad[i] = replace(bad[i], **{field: val})
            assert assess(bad) == verdict
            checks += 1

    for i, field, value, verdict in [
        (2, "placedInside", False, "placementFailed"), (3, "logicalFocusIsTarget", False, "placementFailed"),
        (3, "ownerInputObserved", False, "inconclusive"), (4, "revision", 6, "wrongEvidence"),
        (5, "isolatedWindowFilter", False, "scopeViolation"), (6, "revision", 6, "wrongEvidence"),
        (7, "cleanupMs", 2001, "cleanupFailed"), (7, "activeWork", 1, "cleanupFailed"),
        (7, "discardedPixels", False, "cleanupFailed"), (7, "remainingResources", 1, "cleanupFailed"),
    ]:
        bad = normal.copy()
        bad[i] = replace(bad[i], **{field: value})
        assert assess(bad) == verdict
        checks += 1
    assert assess(normal[:-1]) == "incomplete" and assess(normal[1:]) == "outOfOrder"

    losses = 0
    for i in range(1, len(normal)-1):
        for field, val in [("generation", 2), ("target", 5), ("grant", 7),
                           ("extended", False), ("sameProcessBirth", False)]:
            lost = replace(normal[i], **{field: val})
            # A late callback has to discard its frame and stop immediately.
            abort = [*normal[:i], lost, normal[-1]]
            assert assess(abort) == "abortedCleanly"
            assert assess([*normal[:i], lost]) == "incomplete"
            assert assess([*normal[:i], replace(lost, activeWork=1), normal[-1]]) == "staleDispatch"
            assert assess([*normal[:i], replace(lost, discardedPixels=False), normal[-1]]) == "staleDispatch"
            losses += 1
    print(json.dumps(dict(case="syntheticOnly", steps=len(normal), lossCases=losses,
                          negativeCases=checks+2+losses*3, realAllocations=0), sort_keys=True))


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("assertions required")
    run()
