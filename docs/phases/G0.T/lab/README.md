# Reproducing G0.T

[Gate](../README.md) · [Results](../performance.md) · [Budget proposals](../budgets.md) · [Evidence register](../05-verification-evidence.md)

These are disposable, closed-input experiments. Nothing in this directory forms a product package, default daemon or supported protocol. Use one suite at a time. The normal repository verifier reads the recorded results and runs deterministic fixtures only. It never starts a Mac app, opens a socket to a remote host or takes measurements. Retain captured evidence separately when rerunning.

## Exact host and tools

| Item | Checked version or state |
| --- | --- |
| Baseline | Apple M5, 10 cores, 16 GiB, arm64, macOS 26.6.2 (25G83). Normal active desktop, no CPU pinning, frequency locks, power changes or guaranteed thermal equilibrium |
| SDK | MacOSX 26.5, build 25F70. Deployment target 26.0. Apple CLT Executables 26.6.0.0.1781586589 |
| Swift | Apple Swift 6.3.3, swiftlang-6.3.3.1.3, clang-2100.1.1.101, driver 1.148.6. SwiftPM 6.3.3 |
| C / Objective-C | Apple clang 21.0.0 (clang-2100.1.1.101), Foundation ARC for XPC. Formatting only with clang-format 23.1.0 |
| Rust comparison | rustc 1.100.1, `20ddd01716a87c0fcf06ae4752d85a4abc15bcdf`, 2026-11-25, LLVM 23.1.5, aarch64-apple-darwin. Cargo 1.100.1 `3acc79c0c841844675bc53a605922dbfc441e750`, 2026-11-05. rustfmt 1.11.0-stable |
| Local tools | Python 3.15.2, Apple Git 2.50.1 (155), SQLite 3.51.0 from linked system library, notarytool 1.1.2 (41) located only. No full Xcode, xctrace or importable Testing/XCTest in this CLT |
| External | AeroSpace CLI and server 0.22.1-Beta `381b3e2b6436024636138a3df11d2922860b1830`. tmux 3.7c. OpenSSH 10.5p1 client version query only |

The scope of measured compatibility is this host and operating system. [The old baseline](../../../discovery/P0-05-feasibility.md) has the existing stack details. Compare version output before drawing conclusions across machines.

## Replay and rerun

From this directory use Python 3.11+ for offline checks.

```sh
python3 -B ../verify.py
python3 -B aggregate.py | cmp - ../evidence/metrics.csv
python3 -B scenarios.py | cmp - ../evidence/scenarios.json
```

For a new measurement, use a fresh private directory with no spaces. Run the following **only for an opt-in benchmark** on a matching Mac.

```sh
umask 077
scratch="$(mktemp -d)"
out="$scratch/run"
mkdir "$out"
sw_vers
pkgutil --pkg-info com.apple.pkg.CLTools_Executables
xcrun swift --version
xcrun swift package --version
xcrun clang --version
xcrun --sdk macosx --show-sdk-version
xcrun --sdk macosx --show-sdk-build-version
bash workflow.sh "$scratch"
```

[workflow.sh](workflow.sh) creates a dependency-free mock package only in scratch. It runs tests with an explicit nonzero failure path in debug and release, builds and runs a CLI binary, then assembles a local test bundle, checks its plist, ad hoc signs with runtime flags and verifies it. No graphical Xcode, cert enrollment, bundle launch, upload or install. It probes module availability. An initial attempt to use `swift test` failed to import Testing here. A direct compiler probe also ruled out XCTest. The successful script uses executable test targets. Adopt the same pattern with production fixtures after approval.

If these Rust tools are absent, [prepare-rust.sh](prepare-rust.sh) is a separate, optional network step for the comparative lab only. It needs curl, GnuPG and gpgv. It downloads into a new directory, checks hashes, verifies the [dated manifest](https://static.rust-lang.org/dist/2026-11-27/channel-rust-stable.toml) with the [Rust release key](https://forge.rust-lang.org/infra/other-installation-methods.html) and validates each archive before extraction. Signing fingerprint `108F66205EAEB0AAA8DD5E1C85AB96E6FA1BE5FE`. Manifest SHA-256 `5b7037aed7436905b9c8ebc5af92554df9e045408a294a8f08f216ff7687d273`. No rustup defaults, installer, login shell edits or user keyring. If a key or archive changes, investigate before updating pins.

```sh
mkdir "$scratch/rust"
bash prepare-rust.sh "$scratch/rust"
export PATH="$scratch/rust/toolchain/bin:$PATH"
rustc -Vv
cargo -Vv
```

The qualified [build](build.sh) selects the macOS SDK and uses `swiftc -swift-version 6 -strict-concurrency=complete -O -whole-module-optimization -parse-as-library -warnings-as-errors`. [Cargo](Cargo.toml) uses Edition 2024, `--release --locked --offline`, no crates, opt-level 3, one codegen unit, panic abort, no strip, checked overflow and `-Dwarnings`. The build links C objects directly and Rust staticlib into host trials. C uses `-O3 -Wall -Wextra -Werror`. No fast-math, unchecked Swift build or target-native CPU flag. Most trial order rotates by tier and candidate. Keep thermal conditions, power source, other jobs and background traffic as similar as possible. Do not run competing suites at once.

```sh
bash build.sh "$out"
for bin in calibrate swiftcore rustcore bridge events scheduling ipc xpclab peer circuit platform frames graphical shell
do
  codesign --verify --strict "$out/$bin" || exit 1
done
for suite in core events ipc idle scheduling circuit
do
  python3 -B drive.py "$out" "$suite" || exit 1
done
python3 -B sweep.py "$out"
bash interop.sh "$out"
python3 -B drive.py "$out" interop
bash sanitize.sh "$scratch"
```

The [additional native control](interop.sh) builds two more standalone arm64 executables with the original meter object, Swift optimization and direct `rustc` (same release flags as Cargo). It posts only to a process-local center. The observer reads a thermal enum via Foundation. It emits no machine state or identifier. This and the rate sweep are separate from the original fourteen-executable rebuild study.

The IPC tests use local ephemeral descriptors, an anonymous listener and a 0700 scratch socket. No IP listener. [Diagnostic builds](sanitize.sh) use `-Onone` Swift, C `-O1`, address and thread sanitizers separately. They cover the short Swift stress oracle execution, Unix transport under ASan, and paced and flood inboxes under both. They exclude Rust internals, app framework paths and production code. Do not include their timings.

The following steps are **separately opt-in**. `shell` and `paired` use offscreen AppKit. `frames` uses the real GPU for synthetic images. `native` reads aggregate OS metadata and compares foreground and pointer endpoints. It uses a hidden subprocess exposed only to its own parent, an AX press on a synthetic checkbox and an automatic exit. Existing AX trust is required. Stop on unavailable permission, never request a new grant to complete the benchmark. `observe.py` invokes only two read queries on a running AeroSpace. `subscription.py` starts short-lived CLI subscribers, reads three initial event types, discards the contents and reaps only those children. Neither changes a workspace. `mux.py` starts private, empty-config tmux servers and terminates only their test panes and servers. It does not inspect existing sessions.

```sh
for suite in shell native frames paired
do
  python3 -B drive.py "$out" "$suite" || exit 1
done
python3 -B observe.py > "$out/provider.jsonl"
python3 -B subscription.py > "$out/subscription.json"
python3 -B mux.py > "$out/mux.jsonl"
python3 -B aggregate.py "$out" > "$out/metrics.csv"
python3 -B compare.py "$out"
```

Failed `drive.py` and sweep runs leave a `.pending` file. The initial provider test required exactly 20 rows. The [post-run correction](../performance.md#6-native-calls-a-real-provider-and-synthetic-capture) tests owner-name coverage in the presence of other workspaces. Inspect the first error, keep the failed material private and use a fresh location for another qualification. Remove only the temporary measurement directory once its evidence is accounted for. Never copy diagnostics, generated products or raw session data into the checkout.

## Build repeatability

For [build comparison](builds.py), take `out` from above, then repeat the build from a second clean copy of these sources in a different directory. Use fresh output directories and the same tool versions. The two standard builds use the default flags. For the diagnostic pair, pass `--repeatability` once from each source directory. It sets `SWIFT_DETERMINISTIC_HASHING=1` during compilation and adds `-num-threads 1 -Xlinker -S` for Swift. Keep those options out of timing runs and release builds. Run `workflow.sh` again and identify the two resulting `TestOnly.app` directories. With `second`, `diag1` and `diag2` pointing to the three additional build output directories, and `app1` and `app2` to the two test bundles, run

```sh
for run in "$second" "$diag1" "$diag2"
do
  python3 -B drive.py "$run" core || exit 1
  python3 -B drive.py "$run" circuit || exit 1
done
python3 -B builds.py "$out" "$second" "$diag1" "$diag2" "$app1" "$app2"
```

[Results](../evidence/builds.json) record differences within each pair for the complete executable and the Mach-O `__TEXT,__text` section. A small sample cannot guarantee a deterministic compiler. The script also checks signatures and compares behavior across all four labs, including the original run. It retains multiplicities, case, tier, trial, candidate, counts, rejection/loss and digests, including oracle graph and tree checks. Reporting order can differ between processes. Times and resource counters are excluded. Offline verification recomputes the behavior fingerprint from the archived baseline. A fresh local run is needed to compare builds again.

## Benchmark register

Unless specified, each cell gets an additional, separate allocation-profile trial. [drive.py](drive.py) sets `HAL_LAB_ALLOCS` for profiles, uses private output, bounds process duration, checks required outcomes and writes one JSON object per aggregate. Trials are independent processes per variant and tier, stages share that process. Most stages include warm-up in the digest but exclude it from n. The primary suites ran sequentially on December 15 UTC, 02:18:58–02:23:55. Background desktop and editing activity continued. The short private tmux experiment overlapped the initial mixed shell run. The balanced shell repeat and rate sweep ran separately. Repeatability rebuilds contribute no timings. The additional native binding experiment ran later on the same host.

| Kit | Trial count per cell, warm-up and measured samples |
| --- | --- |
| [Core](Engine.swift), [Rust](engine.rs), [plan](Meter.c) | Nine trials. 64 warm batches, then 12,000 ordinary except create/tree 4,000, 4,000 heavy, 1,600 stress except full projection 1,000. Batch widths 128 lookup/reduce/identity, 64 admission, 32 retire, 16 publish, 8 snapshot/held/direction, 4 solo/frame export, 1 otherwise. Short oracle has 13 unbatched steps |
| [Publishers](Feed.c) and [inboxes](Events.swift) | Five trials. 256 lookup warm-up attempts, no warm thread setup, then 2 × rate offers or a 60,000 offer flood. The [sweep](sweep.py) substitutes a rate argument in scratch alone and runs three trials at each stress rate, no profile |
| Idle | Three independent 12 s condition waits per candidate, no profile. No work offered |
| [Scheduling](Scheduling.swift) | Five trials. Actor stages 64 warm then 2,400 calls. Other stages 32 warm then 2,000 batches of 64 values/references or 360 codec calls, 110 for stress |
| [Streams](IPC.c), [XPC](Anonymous.m), [peer](Peer.c) | Five trials. C 24 warm then 1,200 single reads, 200 event trains, 160 bounded, 128 bulk, 100 concurrent rounds, 400 blocked and 400 recovered. XPC 16 warm then 1,200 small, 50 concurrent, 128 large. Peer 8 warm then 100 connections |
| [Circuit](Circuit.swift) | Nine trials, 64 warm then 2,000 requests. Per-process wait and reducer timing separated. Reader and worker return identical final digest |
| [Shell](Shell.swift) | Five trials. SwiftUI 5 warm then 100 renders. Other modes 20 warm then 240 renders, 1,200 pipeline turns or 30 timed hidden intervals. Paired 18 additional pipeline trials per tier and candidate, no profile |
| [Direct framework control](Interop.swift) and [Rust equivalent](interop.rs) | Ten trials, alternating order, plus one separate allocation trial for each. One new worker thread per process. Per stage 64 warm calls, 4,000 measured samples. No application input or distributed notifications |
| [Native](Native.swift) and [graphical](Graphical.swift) | Platform five trials. Window list 1 warm then 12, otherwise 5 warm then 300 display lists, 100 callback registration pairs and 800 telemetry reads. Ten child trials. Each AX stage 5 warm then 100, one press and one cold GPU evidence path. One separate profile each |
| [Frames](Frames.swift) | Five trials per size. GPU render and readback each 5 warm then 120 calls. PNG 2 warm then 16 encodes and an untimed decode/pixel equality check |
| [Subscription](subscription.py) | 30 sequential fresh clients, 250 ms spacing, 2 s initial observation deadline, 16 KiB limit, 500 ms graceful reap deadline. No warm-up. Nearest-rank p50/p95 and worst, plus summed child CPU. Compare standalone JSON separately |
| [Provider](observe.py) and [tmux](mux.py) | One live series of 30 read pairs with a 2 s deadline, 250 ms spacing. Two isolated server epochs with 5 control connections each. No warm-up or allocation hook. Timing includes client launch. No claim about remote link cost |

## Accounting and blind spots

- [Meter.c](Meter.c) uses `CLOCK_UPTIME_RAW`. Calibration 10,000 adjacent timestamp pairs, median 0 ns, p95 42 ns and max 84 ns without tracing. A 256-byte allocate/use/free stage had 125 ns p95 both ways. The raw results include this measurement overhead. Signposts bracket each main stage using a public fixture label. No Instruments attachment was available. One task reading and sample collection still have cost.
- Each trial records nanoseconds `p50/p95/p99/max`, sample count `n` and operations `ops`. `wall` is elapsed stage time including loop overhead. [aggregate.py](aggregate.py) takes medians per tier and trial set, the worst max, largest physical peak, highest queue and summed ops/loss/reject counts. It never pools p95s into a percentile. Per-operation CPU uses task user plus system converted with Mach timebase. Throughput is completed ops/s. `eventBatch` latency covers 32 frames, while its throughput counts frames. `actor32` uses per-item cost. `dispatch` service time excludes socket wait while its elapsed throughput includes it.
- [XNU resource fields](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/resource.h) supply `foot` physical bytes at interval end, lifetime `peak` including warm-up and earlier stages in that process, `growth` interval change, `irq/pkg` wakeups, `energy` task nJ and `instructions`. `heapDelta` samples malloc in-use bytes. Sample buffers and loop book-keeping affect footprint. Short counters can be zero, rounded or charged in batches. No subtraction of parent baseline, no charge for WindowServer or unobserved helpers. IPC `.peer` rows separately report the responding process. Peer authentication measures client counters. Auxiliary event percentiles share their primary stage's counters.
- Allocation mode uses the process-local [libmalloc logger](https://github.com/apple-oss-distributions/libmalloc/blob/main/src/malloc.c) in these scratch executables only. The hook counts allocation and reallocation notifications and requested bytes. No stack data or addresses escape. It fails if the hook is occupied. A separate calibration required exactly 10,000 allocations and 2,560,000 bytes. This SPI cannot see all VM, framework or GPU activity. Never ship or inject it into the desktop. `traced=0` with `allocs=0` means instrumentation off. Use the profile trial, and treat rates under contention as estimates because tracing changes scheduling.
- `high` is observed queue high or configured simultaneous requests where indicated by the fixture. Zero otherwise means no queue under test. `drops` counts ingress overflow. In the event workload `rejects` includes policy and epoch outcomes, while OS probes use it for failed reads. `feedStats` counters and independent `.peer` and `wire` records retain supporting details. `trials` omits the extra profile. For auxiliary event rows trial 5 is the profile. A successful process exit is required before accepting a suite. Failed development attempts are described in the [gate evidence](../05-verification-evidence.md).

[compare.py](compare.py) first requires complete comparable trials and semantic checks. Return 0 indicates no flagged changes, 1 means a failed check or unreadable data, 2 means review timing or resource changes. Flag p95 above both +25% and +500 ns, CPU/op above +30% and +1 µs, process peak above +20% and +2 MiB, or allocations/op above +20% and +0.5. Also flag changed foreground or pointer endpoints, activation notifications, class counts, tmux reuse, raster drift and a provider p95 increase exceeding both +25% and +5 ms. Changed endpoints require interpretation, since ordinary user activity can cause them. Exclude overload and synthetic waits from the relative timing flags. Inspect idle, saturation, lost work, visual quality and absolute [release budgets](../budgets.md) separately. A change in machine, compiler, test semantics, fonts or text rasterizer requires review before comparing. Relative flags are triage aids. No automatic acceptance or threshold rewriting.
