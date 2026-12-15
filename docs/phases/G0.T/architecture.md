# Runtime, topology and proposed repository

[Specification](../../../SPEC.md) · [Stack](../../decisions/HAL-ADR-0001.md) · [P0 resource and action model](../../discovery/P0-04-control.md) · [Graphics](graphics.md) · [Remote](remote.md)

**Design for review.** Names, commands, limits and interfaces illustrate a coherent implementation. They remain subject to review. The tree below is documentation only. R1, if approved, builds a subset.

## Process ownership

```text
Owner CLI         Agent CLI         Native shell and widgets       MCP facade
       \             |                         |                      /
        +------- authenticated, scoped local session clients --------+
                                     |
Remote SSH stdio bridge -------------+            independent rescue CLI
                                     |                      |
                   session owner and broker         restore last good set
                  /          |             \
         read registry     reducer       projections, health, journal
                 |           ^                    |
           action planner    | bounded ingress    +-- bounded subscribers
                 |           |
        single effect router |      (test doubles only in R1)
                 |           |
      provider lanes and separately supervised children as needed
       AeroSpace CLI        AX/app helper       capture worker
```

Keep one command-line executable for R1 with explicit foreground session and short-query modes. A later signed host can own the same runtime composition. The native shell runs separately once present so a presentation failure cannot take away hotkey policy or diagnostics. Keep the WM authority and its recovery route independent of the shell. An unresponsive AX target, capture worker or risky private provider can then be fenced or reaped without discarding the broker. Do not create a daemon per feature. An app-specific helper gets only exact validated targets and an expiring operation, with its own limited entitlement and no general policy surface. macOS may attribute permissions differently across child and signed helper identities. Verify every actual identity in a disposable login.

| Lifetime | Proposed behavior | Failure and teardown |
| --- | --- | --- |
| One-off status with no owner | Acquire the login-scoped exclusive lock. Start the same reducer and finite reader with no subscription. Return a typed result within 2 s. | Reap children and close lock on exit. Conflicting one-off queries wait within their deadline for a published endpoint or return explicit busy. No extra collector |
| Explicit foreground observation session | Hold the same lock. Create an authenticated private endpoint, new boot/session generation, bounded cache and one supervised subscription per provider. Shell remains under caller control. | EOF policy for an owned pipe, interrupt or termination cancels refreshes, closes endpoint, reaps children and invalidates generations. No auto-respawn |
| Query during a session | Connect to that owner, authenticate, request a scoped projection. No WM command directly from clients. | Verify generation in reply. If authentication fails or endpoint and lock disagree, fail closed. Do not create a second observation owner |
| Bounded watch | Join the explicit session, request starting revision or snapshot and duration/limit. Without a session return a typed prerequisite. | Disconnect removes only this subscription. Slow clients receive a gap and a fresh scoped baseline or are closed |
| Future per-login service | If approved later, one signed job takes the same role using the same exclusion mechanism after a verified handoff | A second registration cannot be the fallback. Rescue must work without the broker. No permanent service authorized now |

For local discovery, partition by effective UID, active console login and boot/session generation. Restrict the short socket path to an owner-only directory checked for ownership, permissions, symlink substitution and address length. Hold a kernel advisory lock on an open, non-inherited file descriptor. Never treat a PID file as liveness or delete the lock file to steal it. Only an exclusive owner can clear a provably stale, owned endpoint. Failure to authenticate a live endpoint is an error. Do not attach SSH sessions to an arbitrary logged-in GUI user. Bridge registration explicitly selects a live console session. Test competing startup, stale endpoint, death after bind, child FD leaks and account changes. Locking coordinates cooperating processes, it cannot constrain an unrestricted local shell.

## Model and execution

| Resource | Stable reference | Instance evidence and invalidation |
| --- | --- | --- |
| Machine, principal, project, agent and task | Locally issued logical IDs with policy version | Login, authenticated channel, task attempt and grant generation. Invalidate on revoke or lost custody |
| Owner workspace, ephemeral workspace, display role | Owner bank and slot persist. Other logical IDs include namespace and retention | Provider alias, attachment generation, topology revision. Distinguish intended placement, actual membership, displayed set, allocation owner and focus |
| App, process, window, UI node | Bundle or recipe is a logical class only | Process launch identity, provider epoch, window token plus generation, AX node lease. A matching title, bundle or PID alone is insufficient |
| Layout, intent, operation | Revisioned graph, request ID scoped to principal and task | Anchor leaf generation, desired changes, preconditions, pending dispatch, causal observation and terminal receipt. Revalidate at each asynchronous boundary |
| File and Yazi session | Root authority and resolved object evidence | Mount generation, parent selection, DDS receiver, process and tab. Re-resolve after rename, peer restart or tab replacement |
| Devices, layer, power, storage, network, services and telemetry | Role and provider-scoped key | Attach epoch, source sequence, validity and error. Signal unknown capability or missing quality explicitly |
| Shell, widget, stream and artifact | Registered component kind and scoped handle | Creator, display lease, privacy, bandwidth, expiry and cleanup owner. Discard late frames after any scope change |
| SSH, tmux and terminal surface | Host and project binding | Transport, server, session, pane, process and presentation generations. Never infer authorization or task success from terminal text |

A provider event carries source, connection epoch, request sequence assigned before awaiting, observation timestamp, completeness, trust and typed values. Maintain **desired**, **observed** and **pending** separately. Track coverage per field and per source. Successful partial reads can refresh their own fields only. A full snapshot can retire absent instances only within verified scope. Never assemble an apparently atomic desktop from a newer membership and stale focus without disclosing the skew. Use a coherent revision or mark the view partial/conflicted. Ignore delayed older replies. A newer invalidation during a read schedules one trailing refresh. A reconnect, revision gap, permission loss or conflicting identity invalidates dependent facts and requires a new baseline. A historical last-good projection may still be helpful with explicit age and cause. It confers no write authority.

### Action and coordination rules

1. **Discover.** Return versioned descriptors filtered by caller and availability. Each includes input/output shapes, target types, prerequisites, allowed effects, background feasibility, grants, OS permissions, deadlines, cancel semantics, idempotency, verification and failure categories. Default deny unknown actions and arguments. R1 builds only the read table. No string command, script or arbitrary provider escape hatch.
2. **Admit.** Bind the real client identity, authenticated delegation, task, operation key and attribution. Lookup under the permitted resource scope. Check fresh evidence, actor, generation, topology, grant, budget, conflicting intents and leases. A display grant covers routine allocation-local work only under its profile. Capture, global foreground, clipboard, credential, destructive, privileged and external effects stay distinct.
3. **Sequence.** The writer admits bounded, synchronous transitions. No await, I/O or framework callbacks inside a commit. For a mutation reserve capacity for its terminal result before accepting it. Immediately reject overload with a retriable reason. In each class resume after the [last principal served](performance.md#can-a-safer-scheduling-rule-account-for-every-request), rechecking readiness and cost. Limit outstanding work per principal across channels so more connections cannot buy priority. Maintain an independent revocation flag and priority path. A human foreground change, including an explicit repeated choice, advances the relevant intent even when state is visually unchanged. Invalidate only affected operations.
4. **Act.** Route a typed plan to the single active writer for the effect domain. Recheck authority, identity and revision just before the downstream call. Bound outstanding provider requests and reconcile at most one pending invalidation. A plan with several steps states dependencies, resource conflicts, deadline, maximum effects and stop policy. A partial result is visible. Compensate only when the prior state and current ownership are still known. No atomicity promise across apps.
5. **Verify.** A downstream success or exit code proves receipt at most. Match a fresh observation of the intended resource and effect. Record operation ID, principal, policy revision, redacted target generation, starting and final revisions, timings, observed effects, status and next safe action. Separate denied, stale, unavailable, overloaded, cancelled before dispatch, superseded, partially applied, verified and effect unknown. Cancellation after a native request can prevent later steps but cannot undo an issued effect. Never retry an uncertain non-idempotent action without reconciliation.
6. **Publish.** Send scoped membership additions, changes **and removals** to authorized subscribers. Sequence within an authorized view, with history and slow-client gaps. Snapshots include their cursor so no delta is lost between seed and subscription. Revocation closes subscriptions and invalidates outstanding read handles. Retain at most the [budgeted history](budgets.md). No new application-derived privilege.

### Local wire and trust

A proposed private framing starts with network-order UInt32 length including a one-byte kind. Bound the length before allocation. UTF-8 JSON control frames ≤ 256 KiB with a schema major, request and stream IDs, revision/cursor, deadline and typed body. Use a negotiated minor and reject unknown required features, duplicate keys, non-finite numbers, malformed lengths, excessive nesting, invalid enums and bodies outside the declared schema. Encode large IDs as opaque strings. Paginate larger scoped snapshots under one pinned revision with a short cursor TTL. Binary frames ≤ 64 KiB carry a separate lease, offset and sequence. No application-level JSON between the reducer and native observers. Precompute only for the same access scope, redaction policy and revision.

On both socket ends check UID, session and audit-token-derived code against the narrow role-specific signing requirement. The [local peer trial](lab/Peer.c) obtained `LOCAL_PEERTOKEN` and looked up the dynamic code with [SecCodeCopyGuestWithAttributes](https://developer.apple.com/documentation/security/seccodecopyguestwithattributes%28_%3A_%3A_%3A_%3A%29). Apply [SecCodeCheckValidity](https://developer.apple.com/documentation/security/seccodecheckvalidity%28_%3A_%3A_%3A%29) using an explicit requirement, including appropriate team and identifier constraints. Bind the caller's separate session proof and authorize every request. Reject stale grants when policy changes. Protect descriptors from inheritance or forwarding. The socket's connection-time audit evidence cannot guarantee which code has a descriptor after exec or delegation. A legitimate CLI can be invoked by another same-user process. Treat uncredentialed CLI use as a low-trust read profile. Future sensitive operations need independent enrollment, OS boundaries and a trusted grant source. For signed XPC helpers set [code requirements](https://developer.apple.com/documentation/foundation/nsxpcconnection/setcodesigningrequirement%28_%3A%29) and explicit allowed classes. The anonymous benchmark has neither production role separation nor a signed service.

**R1 local profile.** The explicit session and client are modes of a single artifact. For the private ad hoc trial require both endpoints to validate code and match the same build's code-directory hash, effective UID and approved login context. Bind each scoped connection to the new session generation. A new build must be started explicitly after stopping the old one. A mismatch, unsupported peer evidence or a live lock with no verifiable endpoint produces an error, never a downgrade. Use one redacted local-reader profile for an ordinary invocation. This identifies compatible code and a login. Human or agent identity remains unproven. Require separately enrolled delegation before distinguishing named agents or exposing sensitive data. If an enrolled signing identity is unavailable, keep the exercise in a local test context and leave release qualification open.

### Three end-to-end examples

| Workflow | Discover and admit | Execute and verify | Degraded result |
| --- | --- | --- | --- |
| Human or remote agent asks why workspace 12 changed | Discover read capability and inspect the same sequenced bank projection and caller scope | Read bounded intent/observation history. Correlate only a known cause. Return text or structured evidence with age and next cursor | Unknown actor if external focus moved. Resnapshot after a gap. Never infer the person from proximity |
| Authorized isolated Yazi reveal, after its own gate | Verify root, mount, session generation, exact loaded parent and unique tab. No clipboard, input or app activation rights implied | Under a session lease address DDS, wait for target-tab parent load, request no-dummy reveal and observe matching hover on the same tab. Reconcile independent selection evidence where supported | Cross-tab load, renamed object or zero exit without hover is unverified. No global broadcast fallback. [P0 findings](../../discovery/yazi-first.md) |
| Render and review in an allocated environment | Discover background-safe app and scoped capture capability, then request allocation and budgets | Arrange by generation, act semantically, verify pixels, publish evidence, release or leave available by policy | Foreground conflicts preempt attention only. On display loss invalidate capture, stop dispatch and reconcile. [Scenario](graphics.md) |

## Proposed monorepo tree

Documentation only. Create targets as their first approved slice needs them. One SwiftPM workspace with explicit target paths, no empty hierarchy. Public, vendor and storage types translate at adapters.

```text
halcyon/
  SPEC.md, docs/, contracts/                    retained decisions and evidence
  Package.swift                               one manifest after approval
  apps/
    cli/                                       R1 commands, finite query or session
    desktop/                                   later AppKit host, SwiftUI settings
    shell/                                     later native displays and widgets
    rescue/                                    independent restore and disable path
  packages/
    model/                                     IDs, generations, quality, effects
    reducer/                                   deterministic facts and projections
    runtime/                                   ingress, lifetime, read registry
    protocol/                                  private framing and view DTOs
    diagnostics/                               health, redaction, bounded explanations
    policy/  layout/  grants/  session/         add at their gates
    presentation/  storage/                    native composition, durable state
  integrations/
    aerospace/                                 R1 read-only provider and transcripts
    macos/  yazi/  terminal/  input/  network/  later typed adapters
  helpers/
    accessibility/  capture/  private-display/  only where isolation is justified
  gateways/
    ssh-stdio/  mcp-stdio/                     scoped broker clients
  tests/
    fixtures/  replay/  properties/  failures/  offline evidence and hostile inputs
    integration/  performance/  recovery/      explicit test executables
  tools/                                       CLI build, verification, release
  release/                                     manifest, schema, entitlements, notices
```

Only model, reducer, runtime, protocol, diagnostics, read adapter, CLI and corresponding tests/tools are anticipated for R1. Policy is deterministic data and decisions. Integrations translate normalized effects or observations through narrow interfaces. The router depends on contracts, never the inverse. The UI, protocols, vendor commands, storage keys and MCP fields can evolve without becoming core identities. No direct SDK imports in the reducer. A process boundary is a containment decision. A target boundary alone suffices for independently testable logic.
