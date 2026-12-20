# G0.T · Production stack review

**Recommendation · Approve [HAL-ADR-0001](../../decisions/HAL-ADR-0001.md) for read-only R1.** Swift 6.3.3, strict concurrency, one sequential state owner, direct macOS bindings, AppKit and Core Animation for the shell, SwiftUI for settings. CLI and shared explicit observation session first. Keep app-facing integrations and blocking work out of the reducer. No production implementation, activation or WM selection has taken place.

**Why Swift** · Rust won many isolated operations. Under a held provider, the Swift host completed the same synthetic stress turn and stale cross-process reply at 18.75 µs p95, Rust-backed at 22.67 µs and hybrid at 19.88 µs. In the balanced native cell test the three were within 0.21 µs at stress. The measured system does not justify a second production language. Swift callback isolation and retained-buffer costs require specific tests.

**Where to spend the effort** · Two sequential, read-only AeroSpace queries took 261.4 ms p95 across 30 pairs. A fresh query per client cannot deliver a 20 ms cached-read goal. One explicitly started session should own observation, history and subscriptions. A finite request can run alone if no owner exists. AeroSpace has no general close notification. Its subscription can prompt a new read. It cannot prove the whole desktop is current. One follow-up check also found a valid extra workspace name. Require all owner slots and classify additional spaces separately.

**What failed** · Both queues lost interactive work under overload. The [offline model](performance.md#can-a-safer-scheduling-rule-account-for-every-request) accounts for every request by reserving outcome slots and turning away excess work. Resuming after the last client served reduced starvation. A real implementation must demonstrate those properties. [Clean builds](05-verification-evidence.md#repeatability-result) reproduced tested outcomes with some differing machine code.

**Which claims remain open** · An isolated checkbox, a GPU state marker and two private tmux servers support narrower claims than a live second seat or secure remote control. Independent input, actual display loss, appearance, frame delivery, filtered system capture, release identities, energy at idle and remote authentication require future qualification. The suite ran on an M5 with 16 GiB. Requalify on the M5 Max.

| Decision question | Evidence |
| --- | --- |
| What did the owner already decide? | [D01–D23](disposition.md), [master specification](../../../SPEC.md), [delta](../../../deltas/HAL-DELTA-0001.md) |
| What is the full architecture? | [24 technology choices](../../decisions/HAL-ADR-0001.md), [process topology and proposed monorepo](architecture.md) |
| Where are the measurements and costs? | [Findings and tradeoffs](performance.md), [399 series](evidence/metrics.csv), [methods and CLI recipes](lab/README.md), [proposed limits](budgets.md) |
| What should Halcyon own? | [86 capabilities](sovereignty.md), [graphical allocation](graphics.md), [remote agents and session registry](remote.md) |
| What changes after acceptance? | [R1 plan and later gates](roadmap.md), [remaining owner decisions](disposition.md) |

### Six-part gate record

[01 Scope](01-phase-specification.md) · [02 Requirements and evidence](02-contract-bundle.md) · [03 Implementation report](03-implementation-report.md) · [04 Changes](04-delta-register.md) · [05 Verification](05-verification-evidence.md) · [06 Owner decision](06-gate-decision.md)
