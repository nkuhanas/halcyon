# R1 · Using the shared observer

[Contracts](02-contract-bundle.md) · [Delta](04-delta-register.md) · [Evidence](05-verification-evidence.md) · [Owner review](06-gate-decision.md)

The tested production source is [fef346f3c559e20a0861a00f7075f8c4c14305f9](https://github.com/nkuhanas/halcyon/tree/fef346f3c559e20a0861a00f7075f8c4c14305f9). The subsequent evidence and documentation changes leave the executable source unchanged. This is an explicit **local, read-only** session. It makes desktop observations available to an owner and authorized local clients. It has no production effect executor.

## Run

Use an eligible local graphical login on Apple Silicon, macOS 26+, with Apple Swift 6.3.3, SwiftPM 6.3.3 and the macOS 26.5 SDK. No third-party package download, Xcode GUI, login item, administrator command or new privacy permission. Use a checkout whose provenance you trust. R1 checks the expected Homebrew AeroSpace 0.22.1-Beta artifact and the reported server revision. No link repair, install or provider launch occurs.

```sh
cd ~/projects/halcyon
tools/build.sh
.build/release/halcyon --help
.build/release/halcyon capabilities
.build/release/halcyon status
.build/release/halcyon snapshot --bank 1 --json
```

Without an owner the last two reads are independent and have different session identities. For several clients or subscriptions, run this in a dedicated foreground terminal and leave it attached.

```sh
.build/release/halcyon observe
```

Use the **same build** from a second terminal in the same checkout.

```sh
.build/release/halcyon health --json
.build/release/halcyon status --bank 2
.build/release/halcyon snapshot --fresh --json
.build/release/halcyon explain
.build/release/halcyon watch --limit 3 --seconds 10 --json
printf '%s\n' '["status"]' '["snapshot","--bank","1"]' | .build/release/halcyon batch --json
```

Press Ctrl-C in the observing terminal to stop. `observe --json` emits a readiness record, then the final health totals on orderly stop. It does not stream observations to stdout. `watch` serves that purpose. A watch can reach its time bound before it reaches its record count. Use `batch --json` to amortize peer checks for serial reads. Reusing an authenticated channel still costs CPU per read. Prefer change notices, then fetch the current projection when needed. Each line is a JSON array of argument strings with a terminating LF. No command strings, nested clients, raw vendor commands or repeated `--json` inside a batch.

### Observed demonstration

The following excerpts omit ephemeral identifiers, display geometry, workspace use and application data. Human and structured output come from the same registry. State and timing change between reads.

```text
$ halcyon capabilities
Halcyon · localReader · read only · schema 1
capabilities   Discover the available reads and limits
status   Inspect workspace focus, coverage and occupancy  [--fresh] [--bank 1...2]
snapshot   Read the scoped workspace, display and window projection  [--fresh] [--bank 1...2]
health   Check the source, freshness, limits and local operation totals  [--fresh]
explain   Explain recent revisions with their attribution limits  [--fresh]
watch (session)   Subscribe to change notices for a bounded interval  [--limit 1...1000] [--seconds 1...3600] [--after CURSOR]
Requires sameLogin, matchingBuild · 32 reads · 24 waiting · 104 streams or leases
Batch · 1024 reads · 60s total · 10s idle
seed carries scoped status, change carries a journal notice, gap requires a new seed
AeroSpace · passive only · incomplete, occupancy from published counts only

$ halcyon status | head -1
Halcyon · partial · cached · AeroSpace 0.22.1-Beta · revision 1
```

From the same session, `snapshot --json` with three selected `coverage` fields lifted for display, `health --json` with selected `health` fields and `watch --limit 1 --seconds 2 --json` reduced to its event names, in order

```text
{"origin":"cached","quality":"partial","backendVersion":"0.22.1-Beta","verifiedFacets":["backend","topology"],"expectedOwnerSlots":20,"completeMembership":false}
{"link":"hintsOnly","maxInFlight":1,"sourceGaps":0,"clientGaps":0}
seed end
```

The session then closed with six completed operations, zero unresolved and all three processes gone. The next watch reported `noSession`, a standalone status returned `finite`, the existing WM answered a version request and the desktop identity checks matched.

## How an agent should read

1. Discover the profile, resource names, parameters and required session with `capabilities --json`. Check `catalog.mutation`, `catalog.membership` and the available actions. Discovery is possible without a reachable provider.
2. Use `health --json` to check link, version, epoch, refreshing state, retry status and ages. `hintsOnly` is the expected continuous link for the pinned provider. The absence of hints conveys no completeness guarantee.
3. Request `snapshot --bank 1 --json`. Bind any result to its session, epoch and revision. Check `fieldStates`, `coverage.verifiedFacets` and `coverage.completeMembership`. A reported occupied slot is evidence from the rail. An empty report cannot prove a safe destination. Neither missing nor stale placement justifies moving a window.
4. Retain the cursor only after accepting the corresponding record. Subscribe with `watch --after` and that cursor. A change is a journal notice. For state, query again and require the same session and at least the advertised revision. On gap, discard continuity, consume a new seed and rebuild the required projection. Recheck each resource when the provider epoch changes. Use a new subscription after a bounded end.
5. Ask `explain --json` about recent transitions. Distinguish evidence from attribution. Never deduce a user's action from the apparent timing of a focus hint. A fresh read can return an explicit conflict. Later attempts may converge without intervention.

## Built structure

One [SwiftPM package](../../../Package.swift), two products and six targets. No plugin loader, separate compatibility runtime, production database, placeholder app, generated package forest or network transport.

| Target | Source and dependencies | Responsibilities |
| --- | --- | --- |
| `DesktopCore` | [packages/core](../../../packages/core/Desktop.swift), Swift standard library | Typed keys and instances, policy, pending reads, evidence, validation, indexes, bounded journal, deterministic projections |
| `LocalSystem` | [packages/system](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/packages/system/Provider.swift) → DesktopCore | Monotonic clock, provider port, OSLog and signposts, task counters, Darwin descriptor, credential and framing primitives |
| `AeroSpaceReader` | [integrations/aerospace](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/integrations/aerospace/Reader.swift) → DesktopCore, LocalSystem | Validated process launch, private supervisor, hint decoding, Core Graphics samples, optional read-only publication normalization |
| `Observer` | [packages/runtime](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/packages/runtime/Session.swift) → DesktopCore, LocalSystem | Read policy and registry, reducer ownership, provider timing, authentication lanes, fair admission, projections, stream delivery and client |
| `Halcyon` | [apps/cli](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/apps/cli/CLI.swift) → all four libraries | `halcyon`. Finite or explicit foreground composition, batch and controlled worker entry. Only this layer chooses the actual adapter |
| `Qualification` | [tests/qualification](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/Check.swift) → all four libraries | `halcyon-check`. Failure ports, synthetic effects, adversarial clients, deterministic replay, timing and counter assertions. Excluded from `halcyon` |

[Fixtures](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/fixtures/replay.json) and the [independent oracle](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/oracle.py) are language-neutral inputs and an external checker. [Native load drivers](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/suite.py) control test populations and aggregate task counters. [Graphical probes](graphics.md) are separate throwaway builds. The G0.T laboratory stays separate.

### Runtime topology

```text
halcyon observe   (one foreground lock holder and serial state owner)
  ├─ authenticated local requests, stream delivery and bounded verification lanes
  └─ halcyon --observation-worker   (dedicated child and private socket pair)
       ├─ pinned subscription      (one per connected epoch)
       └─ pinned version request   (transient during attach or reconciliation)

halcyon status / snapshot / health / explain / watch / batch
  └─ Unix socket to that same foreground owner
```

In finite mode the command itself briefly holds exclusive ownership, constructs the same policy/core/port, waits for one bounded attempt and tears down its tree. It never becomes a listener. A future signed host can supply its own lifetime to `ObservationSession.run` on a dedicated lane. Adopting a different application identity requires new signing, role and client qualification. A future service must displace the foreground owner through an explicit handoff. No two caches own the same desktop.

The owner loop drains cancellation, revocation and writes separately from new client reads. Security checks use a bounded number of independent lanes. A provider read never executes in a reducer commit. Projection caches hold encoded invariant content per scope. Age and diagnostics are sampled separately on each answer. One shared event journal feeds compact subscriber notices. All state lives in memory. No widget or client owns another persistent collector.

## Failure and recovery

| Symptom | Interpretation and recovery |
| --- | --- |
| `noSession`, `alreadyRunning` or `busy` | Watch and batch require an explicit owner. A competing start loses. A transient finite read or capacity reservation can block admission. Reuse the existing owner or back off before a bounded retry. Do not delete the lock directory |
| `unauthorized` | Check console context and executable identity. A rebuilt client can differ from the old owner. Stop the old test session normally, then use one build. No credential, permission or bypass flag is needed |
| `absent`, `incompatible`, `unreachable` or circuit open | Check the supported provider independently. Stop collecting if a version changed. A fresh request can ask for a bounded retry. A change to supported provider identity requires source and behavior review before repinning. Never restart the WM as a side effect of a diagnostic |
| Partial, stale or conflicting | Inspect per-field ages, reasons and last verified or indirect revision. Ask for one passive recheck if justified. Additional polling cannot create missing membership. Neither `--fresh` nor an enabled workspace bar proves truth |
| Reader dies or stalls | Cached reads remain available. A slow declaration, timeout, source gap and retry are distinct. Reconnect clears the old epoch. Client continuity can survive a source gap. Reject obsolete references |
| Observer disappears | End the client operation on disconnect. A later finite query is independent. An exclusive new owner checks and removes only an abandoned owned socket. No auto-resume of a prior cursor without reseeding |

Halcyon never edits the dotfiles, registers a service, binds hotkeys, changes a file handler, activates SSH or replaces an external component. The audited [evidence](05-verification-evidence.md) covers specific process failures and the unchanged WM and bar. It cannot prove arbitrary crash combinations or absence of all side effects in future vendor versions.
