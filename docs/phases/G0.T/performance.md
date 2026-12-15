# Technology results · What actually changes the cost

[Gate](README.md) · [Methods and reproduction](lab/README.md) · [All 399 series](evidence/metrics.csv) · [Proposed budgets](budgets.md) · [Decision](../../decisions/HAL-ADR-0001.md)

**Recommendation for review — keep the runtime in Swift.** Rust often won the isolated computation. That advantage shrank or changed sign in composed workloads. The avoidable costs were maintaining full projections for every consumer, serializing all state, rebuilding UI, moving pixels and repeatedly asking an external provider. The present evidence supports an owned deterministic core, typed in-process state, bounded incremental delivery and a native host. No result selects a production WM.

## Reading the evidence

Measured December 15, 2026 UTC on the active 10-core Apple M5, 16 GiB, arm64, macOS 26.6.2 (25G83). Apple CLT 26.6, SDK 26.5 (25F70), Swift 6.3.3 `-O -whole-module-optimization`, Rust 1.100.1 release `opt-level=3`, one codegen unit, checked overflow, Apple clang 21 `-O3`. No cooling, clock, power plan or affinity changes. Normal background activity. Results describe these programs on this host. Trials are clustered within one session. Small differences and extreme outliers can reflect scheduling. A planned M5 Max with 64 GiB requires independent tests.

| Synthetic tier | Windows | App processes | Workspaces | Displays | Client identities | Widgets | Paced offers/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Ordinary | 30 | 10 | 20 | 2 | 6 | 12 | 100 |
| Heavy | 150 | 50 | 60 | 4 | 24 | 50 | 1,000 |
| Stress | 1,000 | 334 | 200 | 16 | 100 | 200 | 10,000 |

Tables use **ordinary / heavy / stress**. Unless labelled otherwise, each number is the median of per-trial p95s. Each trial uses nearest rank. Divide batch latency by batch width only in the core and scheduler studies. These amortized figures measure service cost, never individual waiting time. A table cell below a 42 ns clock step comes from batching. The [CSV](evidence/metrics.csv) includes sample counts, divisors, p50, p95, p99, extrema, between-trial ranges, throughput, CPU, physical memory, wakeups, task energy, allocations, queue highs, rejections and losses. It suppresses p95 for fewer than 20 samples per trial and p99 for fewer than 100. Unavailable counters stay blank. The JSONL preserves the instrument's unfiltered order statistics. The [methods](lab/README.md) explain scope, warmups, sample bias and limits. No latency percentile includes separate allocation tracing.

- **A** uses a Swift graph and BSP tree. **B** uses the same semantics in Rust, hosted by Swift for the application tests. **C** uses a Swift graph and calls a Rust layout engine. A and B also have standalone runs isolating language/runtime costs. C shares A's graph and B's layout. Repeating a shared implementation would supply no independent evidence.
- [Independent reference](lab/oracle.py) calculates 13-step outputs, membership counts, generations, graph digests, splits and final geometry. 120 workload/variant/tier short results and 108 paired graph/tree postconditions match. Long deterministic runs check agreement including the profile pass. Pixel comparisons are within renderer families. None of these proves equivalence to the full [desktop contracts](../../discovery/P0-01-behavior.md).
- Counts of widgets, displays, clients, streams and managed applications are fixtures. The graphical child, local IPC processes, tmux instances, GPU commands and read-only platform queries are real. There was no synthetic creation of hundreds of actual apps or monitors.

## 1. The decision workloads

[Paired rail trials](evidence/paired.jsonl) · [Mixed renderer runs](evidence/shell.jsonl) · [Socket circuit](evidence/circuit.jsonl) · [Core and ABI](evidence/core.jsonl)

| Cost in µs | A | B | C |
| --- | ---: | ---: | ---: |
| Reduce, admit, transfer, reflow, publish and consume | 0.125 / 0.417 / 3.166 | 0.125 / 0.375 / 2.459 | 0.125 / 0.416 / 2.459 |
| Same logical turn through a private cross-process stale reply | 11.38 / 12.88 / 18.75 | 11.17 / 13.04 / 22.67 | 10.46 / 13.17 / 19.88 |
| Same logical turn through one changed AppKit cell, mixed run | 13.75 / 14.17 / 18.04 | 9.92 / 11.29 / 15.88 | 11.21 / 11.42 / 13.71 |
| Cell run again with candidate order balanced | 9.75 / 10.06 / 13.29 | 9.94 / 9.96 / 13.50 | 9.90 / 10.13 / 13.50 |

Two controls changed the interpretation.

1. The first rail experiment interleaved other, more expensive renderers. A looked slower in that schedule. A separate experiment ran each of six orders three times per tier, 1,200 samples per trial. At stress, paired B minus A p95 differences had a median of +125 ns and C minus A +41.5 ns. B beat A in 4/18 matched groups, C in 9/18. A's trial p95s ranged 12.88–18.38 µs, B's 13.17–17.17 and C's 12.83–17.75. The largest individual heavy C turn was 1.288 ms. All endpoints produced the same final digest and bitmap for each tier. Attribute no systematic win to a few clock ticks. Retain both experiments.
2. In the [circuit](lab/Circuit.swift), an actual provider worker waits behind a semaphore while a separate synthetic source drives turns. Every 8-byte local request gets a 32-byte stale reply with the expected index, epoch and digest. On release the new epoch is fresh. Across 162,000 measured round trips, all variants agreed. Stress median trial p99s were 21.42 / 24.83 / 21.92 µs for A/B/C. One in-flight request. This excludes connection authentication, JSON, native events, actual WM and visible presentation. Staleness is predeclared. Real timeout detection and policy are separate tests.

The C ABI itself was cheap. A repeated identity fold took about 1.6 ns/item in-process, about 2.0–2.3 ns with the Rust call, including loop work. It cannot price an asynchronous callback protocol. Resolving, exporting and consuming 1,000 frames in a caller-owned 16,000-byte buffer took 5.69 µs A, 5.27 µs standalone Rust and 4.84 µs through the B bridge. No per-turn logged allocations at stress in the core or dispatch loop. Boundary cost is dominated by **what crosses, when it is copied, and what has to be proven safe**. Direct FFI overhead alone is a weak argument against hybridization.

## 2. State, geometry and scheduling

[Graph](lab/Graph.swift) · [Rust graph](lab/graph.rs) · [BSP](lab/Tree.swift) · [Rust BSP](lab/tree.rs) · [Scheduling and codecs](evidence/scheduling.jsonl)

| Per-item cost in ns | Swift | Rust | Scope |
| --- | ---: | ---: | --- |
| Create and retire a graph | 875 / 2,042 / 9,791 | 834 / 2,625 / 14,459 | App, display, workspace, client, indexed window rows and one lookup |
| Indexed relationship lookup | 8.5 / 10.1 / 10.1 | 8.8 / 8.5 / 8.5 | ID, app, workspace count and display |
| Partial reduction | 4.2 / 4.2 / 4.6 | 3.9 / 3.6 / 3.6 | Some stale updates, occasional membership change |
| Retire, reuse ID, invalidate generation | 34 / 42 / 44 | 33 / 34 / 34 | Remove, reinsert, verify, adjust counts |
| Materialize a snapshot | 73 / 286 / 2,031 | 42 / 109 / 1,542 | 16 bytes per window in a separate buffer |
| Reduce with an old reader | 42 / 63 / 214 | 31 / 47 / 245 | Old version remains usable across one reduction |
| Change projection | 16 / 29 / 57 | 16 / 29 / 81 | Reusable caller buffer, display-filtered |
| Scan all rows per client | 209 / 1,750 / 50,209 | 167 / 1,542 / 48,875 | Fold every eligible row for every client |
| Admission | 8.5 / 9.8 / 11.7 | 9.1 / 8.5 / 9.1 | Generation, supersession, cancellation and display scope |
| Build BSP | 292 / 1,125 / 7,333 | 209 / 750 / 4,584 | Incremental splits from a root |
| Directional choice | 42 / 219 / 1,516 | 42 / 219 / 1,417 | Linear scan east, vertical offset weighted, ID breaks ties |
| Reflow | 84 / 375 / 2,708 | 84 / 334 / 2,375 | Alternate 3840 × 2160 and 1512 × 982 |
| Transfer and reinsert | 125 / 375 / 2,708 | 84 / 334 / 2,375 | Extract final leaf, visit another root and reflow |
| Same operation on a chain | 125 / 459 / 3,375 | 125 / 375 / 2,250 | Iterative full traversal, up to 999 levels |
| Solo and restore | 73 / 386 / 3,052 | 42 / 250 / 1,979 | Temporary mask, unchanged links |

**Copy amplification.** At stress Swift allocated 56,404 requested bytes for graph creation and Rust 64,088, each over 33 observed allocations. Swift snapshot 16,032 bytes, Rust 16,000. One mutation with a retained old buffer caused roughly 18.2 KB of allocation per attempted event on both sides, including the skipped updates. That is about 182 MB/s at 10,000 attempts/s by extrapolation. Swift CoW is efficient if buffers stay uniquely owned. Rust's explicit clone for a retained view pays a similar cost. Keep storage private, send deltas and share bounded immutable projections. Preserve removals from an old scope and additions to a new scope in the product. This fixture only prices publication to current recipients. The full scan scales with rows × clients, incremental filtering scales with clients.

**Geometry hazard.** The integer split preserves parent area but can leave a leaf with no usable space. After 13 mutations the repeated-branch case has 7 / 127 / 977 zero-area leaves, with none in the balanced case. The [offline counterexample](evidence/scenarios.json) tests a possible fallback. Collapsing an infeasible split into a stack at an illustrative 160 × 90 minimum preserved every leaf ID and the root's full area. Stress balanced required 256 stacks. This is a policy experiment. Actual app minima, overflow affordance, restored focus, closing a hidden sibling and cross-display repair need separate approval and tests.

**Execution model.** At stress one awaited Swift actor submission cost 7.96 µs p95, allocating once. Detaching and awaiting each submission cost 10.08 µs and four allocations. One actor call per 32 events cost 0.25 µs per event, about 8 µs per batch. Sequential, no backlog. Creating and releasing 64 small reference objects cost 22.8 ns/item with one allocation per item against 2.0 ns for preallocated inline values with zero. This includes construction and lifetime management, so it does not isolate the cost of ARC instructions. Use one bounded drain and value rows, avoid one task or reference object per event. Neither actors nor Rust ownership solve out-of-order logical completions.

A five-integer projection of 1,000 resources occupied 20,000 raw bytes, 66,566 JSON bytes or 35,011 binary plist bytes. Swift Codable p95 encode/decode was 0.851/1.060 ms for JSON versus 1.454/2.407 ms for plist. Observed allocations per encode/decode were 5,027/4,032 and 12,087/24,024 respectively. One encoding for each of 100 equal clients would multiply cost needlessly. Share only across **identically authorized** projections. These are Swift host codec measurements shared by the candidates. They do not compare Rust serializers.

## 3. Concurrency and overload

[Swift](lab/Events.swift) · [Rust](lab/events.rs) · [Common producer](lab/Feed.c) · [Events](evidence/events.jsonl) · [Idle](evidence/idle.jsonl)

Each paced implementation received 111,000 offers over 15 untraced runs. Two publishers plus an interactive publisher, 20% interactive. One publisher stalls for 250 ms and catches up. A latest-value client misses deltas after eight held items. All paced offers were accounted for with zero queue drops. Deliberate old epochs, supersession, denial and cancellation are separate outcomes.

| Paced evidence | Swift | Rust |
| --- | ---: | ---: |
| Arrival to end, µs | 44.54 / 19.54 / 3.71 | 24.04 / 17.33 / 3.50 |
| Arrived interactive admission and cache read, µs | 52.92 / 23.21 / 4.62 | 23.79 / 18.38 / 4.42 |
| Scheduled time to end including stall, **p99 ms** | 196.55 / 205.02 / 207.54 | 194.15 / 205.34 / 204.71 |
| Median process CPU, % of one core | 0.244 / 1.295 / 4.158 | 0.215 / 1.178 / 3.914 |
| Physical footprint at end, MiB | 1.56 / 1.63 / 2.00 | 1.05 / 1.13 / 1.52 |
| Largest ingress queue | 1 / 3 / 16 | 1 / 2 / 4 |
| Completed/s including deliberate startup offset | 100 / 998 / 9,975 | 100 / 998 / 9,976 |

The surprising improvement at high rates is consistent with less time spent waking an idle thread. Frequency, scheduling and timer coalescing were uncontrolled. Paced interrupt wakeups were near the offered cadence, with about 10,000/s at stress from the three synthetic producers. That is a cost of this harness and a reason to coalesce real invalidations. In 3 × 12 s of waiting on an idle condition per candidate, median CPU time for a whole interval was 55.75 µs Swift and 43.29 µs Rust. Each interval recorded one interrupt wakeup at the deadline and zero package wakeups. No WM, subscribers, UI or timers beyond the single expiry. This is a floor.

Both paced runs discarded 230 old-epoch events and classified 1,360 cancellations per implementation. Swift flagged 10,380 simulated slow-consumer gaps and 1,379 latest-value recoveries. Rust had 10,376 and 1,384. Several gaps can occur before one reset. No complete client replay was tested. The latest-value client is a pressure fixture. The fastest path during stalls is a separate local read, with worst arrival-to-result 182 µs Swift and 86 µs Rust across tiers. It cannot make newly requested provider data fresh.

**Failure under overload.** In fifteen independent 60,000-event floods per implementation, the 32 interactive and 224 normal slots reached capacity. On 900,000 offers Swift lost 675,890 including 114,113 interactive. Rust lost 715,140 including 134,997 interactive. At stress, processed interactive p95s (including policy denials, excluding old epochs) were 70.0 and 33.4 µs and overall served rates were 2.17 and 3.30 million/s during short bursts. Tail measurements omit drops. The two workloads shed different traffic. These rates cannot support a sustainable throughput claim. **Neither queue is acceptable as production admission.** Reserve out-of-band cancellation and revocation, reject overload visibly with a retry rule before admission, never drop a committed operation, coalesce replaceable observations and force a snapshot after a gap.

### Where the paced fixture falls behind

A [rate sweep](evidence/sweep.jsonl) fixed stress resources and varied just the intended cadence. Three trials per point per language, one 250 ms provider pause each. The first loss occurred somewhere above the 100k tested point in this run. There is no fixed cliff.

| Intended/s | Achieved Swift / Rust per second | Swift / Rust queue high | Swift / Rust losses summed | Scheduled p99 ms, Swift / Rust |
| ---: | ---: | ---: | ---: | ---: |
| 10,000 | 9,975 / 9,975 | 3 / 4 | 0 / 0 | 208 / 208 |
| 25,000 | 24,937 / 24,938 | 3 / 6 | 0 / 0 | 207 / 207 |
| 50,000 | 49,874 / 49,875 | 22 / 61 | 0 / 0 | 213 / 213 |
| 100,000 | 99,747 / 99,750 | 30 / 54 | 0 / 0 | 229 / 229 |
| 250,000 | 160,570 / 159,174 | 211 / 256 | 29 / 137 | 1,097 / 1,120 |
| 500,000 | 167,724 / 169,319 | 88 / 29 | 0 / 0 | 3,878 / 3,826 |

At 250k Swift lost 29 interactive requests and Rust 69, each in one of three runs. A dedicated lane can fill while the global queue has space. At 500k the synthetic producers themselves fell seconds behind their schedule. The near-empty receiver and sub-10 µs interactive arrival p95 conceal missed deadlines. This is a saturation bracket for the combined generator, scheduler and consumer. Neither sustained 500k/s. Record scheduled and received times plus losses. Tail latency conditional on an already delivered event is insufficient.

### Can a safer scheduling rule account for every request?

[Finite model](lab/admission.py) · [Exact outcomes](evidence/scenarios.json)

The negative results above prompted two separate **untimed policy tests**. First, reserve a slot for the operation through verification, use a separate revocation path and return busy before acceptance when full. With two slots, enumerate the 40,320 orders of three offers, a foreground supersession, a background revocation, a cancellation, an issue step and a verification step. Finally drain any remaining work. Compare both dispatches and outcomes to an independent calculation from event positions.

All 120,960 requests received a modeled decision. Of 55,944 admitted, 36,936 were stopped before issue, 4,830 were verified and 14,178 ended with an unknown effect after authority or intent changed in flight. No silent loss. A request stopped after issue must remain distinguishable from a pre-dispatch cancellation.

Second, start with 100 ready clients, one offer each for 120 rounds. Reserve up to 32 results, limit each client to one and let a client that never reads occupy its slot for four rounds. Rotate the start of the ready list under otherwise identical conditions. Count a completed result even when that client never retrieves it. Excess requests receive busy in the model.

| Ready-list rule | Completed | Busy | Clients never served | Completed per responsive client | Longest refusal streak among responsive clients |
| --- | ---: | ---: | ---: | ---: | ---: |
| Always start at client 0 | 3,750 | 8,250 | 68 | 0–120 | 120 |
| Advance 32 regardless of service | 3,782 | 8,218 | 0 | 33–39 | 6 |
| Resume after the last client admitted | 3,774 | 8,226 | 0 | 37–38 | 3 |

Use the last rule as the starting point for fair service among ready principals. Give revocation and human supersession an independent path. The experiment counts service rounds with a fixed ready set. It gives no wall-clock bound, crash durability, guarantee of receiving a refusal over a stalled socket or proof for changing memberships and unequal-cost jobs. The measured Swift and Rust binaries still use the original lossy queues. Retest in the future runtime under contention.

## 4. IPC and local authentication

[IPC counters](evidence/ipc.jsonl) · [C transport](lab/IPC.c) · [Peer identity](lab/Peer.c) · [Anonymous XPC](lab/Anonymous.m)

| Round trip in µs | Socketpair | Two pipes | Anonymous NSXPC |
| --- | ---: | ---: | ---: |
| Cached 16-byte/window projection | 9.29 / 13.25 / 30.12 | 9.29 / 12.25 / 15.38 | 22.75 / 23.17 / 22.08 |
| 96-byte receipt | 9.42 / 12.96 / 15.38 | 9.08 / 12.67 / 13.21 | 23.12 / 23.00 / 22.79 |
| Concurrent requests, 6 / 24 / 100 | 12.17 / 26.92 / 1,483.58 | 12.17 / 22.54 / 94.62 | 52.67 / 189.58 / 884.79 |
| Subscription train of 32 updates | 68.75 / 126.25 / 455.54 | 68.83 / 118.62 / 373.71 | — |
| 1 MiB copy | 883.79 / 1,502.58 / 1,857.58 | 220.92 / 202.50 / 308.67 | Different path |
| 1 MiB shared plus descriptor | 26.17 / 24.04 / 29.71 | 25.58 / 29.50 / 28.88 | — |

Two real processes used inherited socketpairs or pipes, with many outstanding connections multiplexed by a single generating process. A single server polls descriptors, scans clients linearly, keeps one pending frame per client and checks epoch and length. Canned lengths and sequence-checked frames measure transport. They omit semantic contract validation. At stress the socket delivered 512-byte capability reads in 15.33 µs, metadata in 15.21, a 256 KiB reply in 486.46, and receipts in 15.17 both while another client never drained 1 MiB and after it disconnected. The rise at 100 clients warrants bounded per-loop work and a readiness-based scheduler before adding more simultaneous clients.

The anonymous Foundation XPC sample delivered an existing 1 MiB NSData at 88.46 µs at stress **in one process** over one connection with outstanding calls. It validates framing. Cross-service latency, sandbox policy and independent signing remain open. The anonymous map experiment used one previously shared buffer, one writer and one outstanding request. The server copies once. The client checks a generation stamp and samples page ends. No immutable handle transfer, multi-reader correctness, acknowledgement security, encoding or confidentiality proven. Do not give agents a writable shared mapping. Use streams for small state. Where measured and justified, negotiate short-lived read-only handles for local pixel transfer separately.

Independent named AF_UNIX trials in a private directory checked both peers' UID, audit-token-derived code, matching ad hoc code hashes and rejection of a deliberately wrong identifier requirement. Median p95 212.21 µs, worst 519 µs over 500 timed connections, zero rejected test pairs. This excludes client process launch, enrolled principal verification and production signature checks. The data supports a local rendezvous for multiple independently launched clients. Pipes remain attractive for an already related parent and child. Do not pay the price of an authenticated network listener to connect processes on one login.

### Direct native bindings

A fair objection to B's integration score is that a Rust component could call the framework itself. A [standalone control](lab/interop.sh) removed the Swift host from the Rust path. On one worker thread per process, [Swift](lab/Interop.swift) used the SDK importer. [Rust](lab/interop.rs) called Core Foundation directly and used typed [Objective-C messages](https://developer.apple.com/documentation/objectivec/objc_msgsend) on a borrowed singleton. Identical calls, [ten alternating-order trials each](evidence/interop.jsonl), one extra profile each.

| Native operation | Swift median trial p95 / p99 | Rust median trial p95 / p99 |
| --- | ---: | ---: |
| [Thermal state property](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property), no value retained | 42 / 42 ns | 42 / 42 ns |
| Register and remove one observer | 229.5 / 271 ns | 229.5 / 250 ns |
| [Process-local notification](https://developer.apple.com/documentation/corefoundation/cfnotificationcentergetlocalcenter%28%29), callback and property read | 188 / 250 ns | 188 / 229 ns |

Both handled exactly 4,064 posts including warm-up per run, with zero deliveries on the two probes after observer removal. One logged 48-byte allocation per delivered notification on both. Median individual property timings rounded to zero. The 42 ns timer step and p95 notification ranges of 167–334 ns Swift and 167–542 ns Rust preclude a meaningful ranking here. This is synchronous on the posting worker with a live context. It does not cover inter-thread delivery, teardown during callback, AX IPC, an AppKit run loop or telemetry accuracy.

Rust is credible as a direct adapter. The lab had to supply the selector signatures, pool lifetime, CF ownership and callback context explicitly. A reviewed binding such as [objc2](https://docs.rs/objc2/latest/objc2/) could encapsulate much of that responsibility. No crate performance or maintenance cost was measured. The remaining penalty for B is architectural. The selected shell and settings still use Apple frameworks, and the proposed Swift implementation already meets the fixture scale without translating the application model.

## 5. Native presentation

[Offscreen results](evidence/shell.jsonl) · [Fixture](lab/Shell.swift)

| One change per logical display, µs | Ordinary | Heavy | Stress |
| --- | ---: | ---: | ---: |
| AppKit, draw just changed cells | 23.25 | 38.96 | 160.96 |
| AppKit, redraw every cell | 334 | 1,052 | 3,957 |
| Core Animation property transaction only | 0.62 | 1.17 | 4.12 |
| Core Animation, force bitmap render | 644 | 1,795 | 8,561 |
| SwiftUI, retained observable cells and ImageRenderer | 253 | 541 | 2,485 |
| SwiftUI, recreate strip and renderer | 1,709 | 5,122 | 21,924 |

Two, four or sixteen offscreen 1440 × 34 pt surfaces at 2×, with all workspace and widget labels divided among them, including a hit query. This measures updates to text and backgrounds. Each renderer uses its own layout and typography. Core Animation transactions omit compositor work and bitmap renders use a different path from onscreen composition. Recreating a SwiftUI graph per frame produced a 495.77 ms single outlier at stress and about 72,619 logged allocations per update. Retaining reduced this to about 3,771. AppKit changed cells needed 128 at stress. Start with an AppKit view per rail, targeted invalidation and retained layers where appropriate. SwiftUI is viable for settings and slower content. No custom Metal renderer is justified.

Each renderer had to yield nonblank changed pixels for every active surface. Full and partial AppKit raster fingerprints initially disagreed for fractional widths. Snapping boundaries to backing pixels made them agree. Retained and rebuilt SwiftUI also agreed within that family. An unordered nonactivating panel and a popover were constructed and stayed hidden. Hidden surfaces had unchanged pixels across 30 timed run-loop intervals. These intervals force wakeups for the test. Actual pointer hit delivery, focus, popover anchoring, occlusion, notch layout, visibility suspension and frame deadlines on a live display remain open.

## 6. Native calls, a real provider and synthetic capture

[OS and child](evidence/native.jsonl) · [External provider](evidence/provider.jsonl) · [Synthetic pixels](evidence/frames.jsonl) · [Graphical boundaries](graphics.md)

| Observed call | Median of trial medians | p95 where supported | Worst observed | Scope |
| --- | ---: | ---: | ---: | --- |
| Display enumeration and bounds | 26.42 µs | 35.67 µs | 4.17 ms | Active CG list only |
| Register and remove display callback | 42 ns | 42 ns | 167 ns | At timer resolution. No reconfiguration or event delivery |
| Host VM counters and thermal enum | 625 ns | 667 ns | 22 µs | Sample call only |
| List and parse CG window bounds | 3.62 ms | — | 7.46 ms | 12 per trial, five trials. No content retained |
| AX identity | 34.0 µs | 41.92 µs | 65.17 µs | Child PID, timeout, role and identifier |
| AX position and size | 54.35 µs | 64.56 µs | 83.79 µs | Two attributes from a cooperating control |
| Subscription to first matching JSON event | 19.56 ms | 56.12 ms | 158.13 ms | One series of 30 child starts |
| Subscription to all three requested event types | 19.62 ms | 56.22 ms | 158.16 ms | Same processes, starting before spawn |
| Stop and reap that CLI child | 1.39 ms | 4.00 ms | 4.15 ms | Terminate, wait and close pipe |
| Two sequential AeroSpace CLI queries | 179.25 ms | 261.40 ms | 279.01 ms | One series, 30 fresh client pairs, including spawn and a minimal syntax check |

AeroSpace 0.22.1-Beta `381b3e2` was already running. Both workspace banks matched every time. First pair 216.25 ms, zero timeouts/failures and 799 ms accumulated client CPU over the series. This excludes the full adapter, consistency checks, startup of the server and any subscription. It does not establish a production cold-start result. [P0 measurements](../../discovery/P0-05-feasibility.md) give additional WM tail and identity context. Fresh reads explain why a cached reply must not wait behind an active refresh.

**Subscription follow-up.** [All 30 clients](evidence/subscription.json) produced parseable focus, focused monitor and focused workspace event types, terminated and were reaped. Cumulative child CPU 437 ms. The [probe](lab/subscription.py) requests only those types and keeps no payloads. These measurements are separate from the read pairs. Seeing all three types does not establish an atomic baseline, a lossless stream or teardown inside the server. A concurrent event can satisfy a type check. No focus, workspace or monitor change was induced.

The [pinned event set](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/docs/aerospace-subscribe.adoc#L35-L47) lacks a general close, move, geometry or membership invalidation. The [server](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/subscriptions.swift#L13-L59) iterates the requested set and omits detection and binding from initial messages. The [wire event](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/model/ServerEvent.swift#L3-L23) has no resumable cursor. The [CLI](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/Cli/_main.swift#L134-L151) flushes individual lines. Reconcile on demand, expose coverage and age and use hints only. Local revision continuity cannot repair a missed provider fact.

**One check failed after the timing series.** The original two-query probe required exactly 20 rows. A subsequent read returned 21 unique names including all 20 owner slots. A separate read found only names covered by [the reference](../../discovery/P0-01-behavior.md), which allows internal `0` and `soloN`. No observed workspace identity or user action was retained. The corrected [classification](lab/observe.py) requires the complete unique owner set and separates internal-looking and unclassified extensions. The same two reads then passed in 179.72 ms. [Ten offline cases](lab/scenarios.py) cover duplicates, malformed names, missing slots, hidden namespaces and extensions. Keep the original 30 timed pairs unchanged. No attribution of the new row to a gesture or to the subscription.

| Synthetic image | GPU render + wait p95 | Readback p95 | PNG p50 / worst | Encoded bytes | Peak process footprint |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1280 × 720 | 0.627 ms | 0.378 ms | 3.88 / 4.10 ms | 25,596 | 50.72 MiB |
| 1920 × 1080 | 0.853 ms | 0.878 ms | 8.69 / 9.98 ms | 54,379 | 63.91 MiB |
| 3840 × 2160 | 1.046 ms | 5.138 ms | 34.53 / 35.04 ms | 206,269 | 135.69 MiB |

Real Core Image on Metal and ImageIO, known block pattern and sentinel. Decoded bytes matched. Stages timed separately. A 4K BGRA buffer is 31.64 MiB. Compression here is unusually favorable. No user image, camera, system recording, live ScreenCaptureKit stream, WindowServer capture, network transfer or video encoding. At 4K even this PNG median exceeds a 30 Hz frame period. Use demand-limited stills and separately qualify VideoToolbox for streaming.

Task energy counters for PNG encode were approximately 26 / 62 / 243 mJ per frame. They are kernel estimates charged to this process, exclude other processes and may omit GPU costs. Even calibration and short work sometimes report zero. Derive no battery-life or machine-wattage claim from them. [Budget proposals](budgets.md) call for matched longer trials, separate task and system accounting and a representative mix before adoption.
