# G0.T · Verification evidence

[Lab and exact commands](lab/README.md) · [Aggregate results](performance.md) · [Budget proposals](budgets.md) · [Artifact hashes](SHA256SUMS)

December 15, 2026 UTC, M5 16 GiB, macOS 26.6.2 (25G83). Build and live samples are a point-in-time record. Machine identifiers, original logs, user activity, screenshots, terminal output and authenticated material are excluded. All JSONL consists of test counters, synthetic result digests, profile aggregates or sorted timing distributions. No chronological user input trace.

| Evidence class | Checked fact | Does not establish |
| --- | --- | --- |
| Build | Two scratch Rust extractions checked against the signed manifest. Fresh optimized build, 14 Mach-O signatures verified. SwiftPM dependency-free debug/release checks, CLI linked to system SQLite, plist validation and ad hoc signed test bundle passed | Developer ID, entitlements, notarization, reproducible signed archive or permission inheritance |
| Diagnostic | Scratch Swift/C address and thread sanitizer exercises completed with no reports in the covered cases. Signposts compiled. CLI native counter profiles and separate allocation calibration ran | Instruments timelines, Rust sanitizer coverage, absence of races or memory errors elsewhere |
| Synthetic | [Core](evidence/core.jsonl), [scheduling](evidence/scheduling.jsonl), [local native callbacks](evidence/interop.jsonl), [idle](evidence/idle.jsonl), [events](evidence/events.jsonl), [sweep](evidence/sweep.jsonl), [IPC](evidence/ipc.jsonl), [circuit](evidence/circuit.jsonl) | Production graph, scheduler, broker security, real clients or live WM operations |
| Hidden and GPU | [Shell](evidence/shell.jsonl), [balanced repeat](evidence/paired.jsonl), [native reads and child](evidence/native.jsonl), [encoding](evidence/frames.jsonl) | Actual desktop capture, app compatibility, visible frame cadence, virtual display or independent seat |
| Read-only local and isolated | [AeroSpace](evidence/provider.jsonl) passed 30 pairs. [Subscriptions](evidence/subscription.json) passed 30 starts and stops. Client/server 0.22.1-Beta. A separate aggregate recheck of local top-level diagnostic report headers found three AeroSpace reports, all 0.21.3-Beta. [Private tmux](evidence/mux.jsonl) reproduced ID reuse | No crashes since upgrade as a universal claim, no SSH or remote service qualification |
| Offline | [Scenario results](evidence/scenarios.json), [independent oracle](lab/oracle.py), [review verifier](verify.py) | A running production system or new permissions |

## Repeatability result

[Four builds and two package trials](evidence/builds.json) · [Comparison procedure](lab/README.md#build-repeatability)

All 56 original lab executables passed local signature verification. All four runs agreed on the selected deterministic fields of 1,432 core and 180 circuit records each. Two SwiftPM scratch workflows passed in both debug and release. Their ad hoc signed fixture executables had identical `__TEXT,__text` sections and different file bytes.

The default optimized pair matched 11/14 executable files and 13/14 text sections. The mixed shell had different instructions around `Tree.solo`. Object paths in linker metadata also varied. An isolated diagnostic rebuild of just the three mixed executables matched once. On a fresh **full** diagnostic pair with one compiler thread, deterministic compiler hashing requested and linker debug entries omitted, 12/14 files and text sections matched. `swiftcore` and `circuit` now differed, again with code variation at `Tree.solo`. No conclusion about compiler root cause. Do not discard symbols or use these options as a release fix. This supports repeatable test outcomes on the covered paths. It leaves bit-for-bit reproduction open. Ship and verify the exact qualified artifact and matching symbols.

## What went wrong and what changed

- Swift 6 compiled a C publisher callback and a GCD exit handler with inherited main-actor isolation. Both trapped in the disposable processes. The corrected C function is nonisolated, the exit handler explicitly sendable. Rebuilt runs verified thread delivery, queue behavior, child completion and cleanup. Treat imported callback annotations as a testable assumption.
- The initial hand-extracted Rust layout left rust-objcopy unable to load LLVM during strip. The [reproduction script](lab/prepare-rust.sh) supplies its local library path, verifies the binary and avoids strip in comparisons. These development failures can leave OS-generated diagnostic reports. No reports or local GnuPG material were copied into Git.
- The initial SwiftPM smoke test could not import Testing, and a separate compiler check found no XCTest. The corrected mock workflow executed checks with explicit exits in both configurations. Full Xcode and xctrace were unavailable. Ad hoc runtime signing was tested, with no system permission change.
- Equivalent dirty-cell and full redraws initially had different final pixels at fractional edges. Snapping shared edges to backing pixels resolved the mismatch. The mixed benchmark appeared to favor the Rust variants. All six candidate orders were retested and are reported separately.
- A stopped test tmux server left a pathname behind. The private fixture checks endpoint closure before deleting only its own stale socket. A replacement pane process can preserve the same pane ID. Release cannot rely on path or pane ID alone.
- A separate post-subscription read failed the old exact-row-count rule. All 20 owner slots were present. The [revised check](performance.md#6-native-calls-a-real-provider-and-synthetic-capture) passed a follow-up read and ten synthetic cases without touching any workspace. R1 must tolerate internal names and dynamic extensions without guessing their ownership.
- Deliberate queue overload lost interactive work and the unconstrained deep split produced unusable leaves. These are reproducible negative results, even though trial accounting and hashes pass. Do not reuse the fixtures as production admission or placement policies.

## Offline replay and integrity

Run the three [root checks](../../../README.md#check-the-draft). The historical P0.0 verifier checks eleven original logical inputs using the [archived draft](../../../SPEC-0.1.0.md), plus cross-document links, 7 original gate packages, 9 observation steps and 9 rejected mutations. The discovery verifier retains its 8 reports, 74 initial capability rows, 22 questions, 12 upstream comparisons, 178 tracked reference entries, 83 emissions, 56 distinct chords, 12 split cases, 7 Yazi modes and synthetic action/receipt checks.

The G0.T verifier checks 15 master requirements, 23 dispositions including one pending technology choice, 86 capabilities, 24 layer decisions, 3,718 aggregate records, 399 derived series, deterministic oracle and policy outcomes including [40,320 reservation orders](lab/admission.py) and three fairness cases. It detects a missing sample, corrupted expected digest, inconsistent raster output, failed AX action, unexpected evidence field, missing callback sample, wrong image width, impossible drop count and invalid order statistic. A focus endpoint mismatch triggers review because human activity could also explain it. Only aggregate counter fields, limited fixture labels, sorted distributions and synthetic fingerprints are allowed in trial rows. This format check complements manual privacy review. Hash equality proves byte consistency with the manifest. The Git commit supplies the review reference. No hash, signature or test can confer owner approval.

From the repository root, these commands independently check the new manifest and the historical one at its original paths in a separate temporary tree.

```sh
shasum -a 256 -c docs/phases/G0.T/SHA256SUMS
review="$(mktemp -d)"
git archive 97f47e4eea46ea464454a1b06d1cbeb2267f2162 | tar -x -C "$review"
(cd "$review" && shasum -a 256 -c docs/phases/P0.0/SHA256SUMS)
```

[Owner review remains pending](06-gate-decision.md).
