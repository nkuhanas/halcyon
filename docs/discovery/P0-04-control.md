# P0-04 · A machine model shared by the owner and agents

[Review](README.md) · [Capability register](P0-02-sovereignty.md) · [Synthetic action and failure cases](examples/reveal.json) · [Shell design](shell.md) · [Evidence](P0-05-feasibility.md)

**Proposal for review.** One per-login runtime owns a versioned, local model and a small registry of approved effects. A physical command, rail, native inspector, CLI or agent can ask the same question, request the same action and see its outcome. Policy determines what each may see and do. The WM remains replaceable. The smallest useful product explains the desktop even when it cannot change it.

## 1 · Boundaries and process choices

```text
physical roles → named shortcut ┐
rail, native inspector, palette ├→ principal + typed request → policy and domain writer
CLI or optional MCP gateway    ┘                 ↓                     ↓
                                        operation journal       one adapter
                                                ↑                     ↓
                                      versioned observations ← bounded re-read
                                                ↓
                                    filtered snapshots and events
```

- **One monorepo and release.** Swift value types and pure reducers for identities, desired state, layout and admission. Swift actors for resource coordination, an ordered journal and asynchronous adapters. AppKit on MainActor for native surfaces, SwiftUI where it earns its cost. One desktop application and a thin client are enough initially. The diagram shows calls and data flow, not processes. No public ABI, generic plugin host or network listener.
- **Adapters are narrow.** Expose typed observation, effect, verification, cancellation support and health. Keep command parsing, permission probes, units and vendor versions inside. Pin executable identity, pass argv without shell interpolation, bound output and cleanup. Never offer a generic shell, AX command, AppleScript evaluation, HTTP proxy, unfiltered vendor CLI or arbitrary file access as the common interface.
- **Isolation follows evidence.** One slow application must not block rendering, other clients or emergency revocation. Limit in-flight AX work per app and total, use native messaging timeouts and independent queues. A Swift task timeout cannot interrupt a hung synchronous native call. If the stall trial fails, put the specific AX/private bridge behind a restartable per-user XPC helper with a new epoch, no retained grants and independently qualified privacy identity. Keep the deterministic planner in process. Never load untrusted agent code in the signed WM or UI.
- **One writer per domain.** Read-only observers initially own zero mutations. AeroSpace and current scripts keep control until an explicit handoff. After handoff, one adapter issues a particular effect, even when the service delegates the final OS call. Exclude legacy shortcuts, callbacks and launch agents that can still write that domain. A per-user singleton can serialize Halcyon instances. It cannot fence arbitrary external apps. Detect outside mutation, adopt new evidence or suspend that writer. Never fight a human or another WM by repeated reconciliation.

## 2 · Resource identities

Expose opaque references plus kind, generation, provider, revision, observed time, authority scope, quality, relationships and supported operations. The notation `kind:epoch:token` is illustrative. Tokens resolve server-side in the caller's scope. They are neither bearer grants nor raw database keys. Durable logical keys can be re-resolved. Ephemeral objects cannot be silently retargeted.

| Resource | Durable aspect | Session instance and invalidation |
| --- | --- | --- |
| Machine and login | Local configuration ID | Console session, boot and runtime generation. Revoke foreground grants on lock, logout, user switch or loss of console |
| App installation and process | Bundle identity plus expected signing requirement and selected installation | Process PID + start identity + login. Invalidate on exit or replacement. No PID-only control |
| Window | Optional app-owned document restoration key, never assumed | Backend epoch + vendor window token + process identity + creation generation. CG pair as evidence, AX handle as expiring capability. Invalidate on replacement, alias conflict or reconnect |
| UI element | App-specific semantic query where known | Process, window, subtree generation and short-lived node handle. Re-resolve and check unique role, state and action near dispatch |
| Display | Owner role, e.g. laptop or external, with matching preferences | Current display ID + topology generation. Match UUID/attributes conservatively. Identical monitors may need owner binding |
| Workspace and layout | Logical 1–20 with bank, separate internal stash IDs | Assignment revision, tree revision, local node ID and leaf/window relation. A plan references the exact prior tree and display geometry |
| Volume and file | Volume identifier plus available file identifier or scoped bookmark | Mount instance, path resolution and file revision. Revalidate rename, alias, provider hydration, root and final identity. A path alone is insufficient |
| Yazi and terminal | Optional purpose, workspace and launch recipe | Bus generation + client + process + tab, correlated with an exact Ghostty instance/surface. End on exit, stale handshake or tab replacement |
| Input device and layer | Owner-defined profile with device match | Attachment generation and active rule revision. Held state expires on detach, lost events or stream handoff. Report unknown instead of a guessed layer |
| Shell surface or widget | Built-in definition or explicitly pinned owner recipe | Display binding, creating principal, instance generation and expiring lease. Remap or remove on screen loss |
| SSH, tmux, remote desktop | Named target and verified connection policy | Transport, peer, pane and remote session generations are distinct. A reattached pane is not a new connection authorization |
| Services and network | Service spec, interface role, approved VPN profile | Service instance, path generation, actual route and observation source. Invalidate on restart, network change or wake |
| Audio and capture | Preferred device identity or capture purpose | Current device object and route generation, or independent capture ID, source, recording sink and owner. Never stop the global current recording by default |
| Telemetry | Metric ID, unit, denominator and sampling definition | Sample window and source generation. Expires on gaps or hardware changes. Unknown is distinct from zero |
| Config, policy and permission | Content digest, schema ID, grant ID and principal | Activation revision, enrolled principal, policy epoch, expiry and effective macOS preflight. Revocation invalidates pending effects |
| Operation | Principal-scoped receipt while retained | Runtime epoch, operation ID, request digest, progress, effects and readback. Expiry returns unknown history, never implicit success |

**Examples of lost identity.** A new app now owns PID 512. An old reference fails `staleTarget` even if the title matches. A window survives but its workspace assignment changed. Fail `staleRevision` and return an allowed refresh selector. Two matching AX rows return `ambiguous` with non-sensitive disambiguators. Never pick the first row. After restart, automatic restoration may use a new verified document match only under an explicit restoration policy.

## 3 · Truth, intent and pending work

Use separate stores for **desired** (approved mapping, requested placement and policy), **observed** (provider facts and freshness) and **pending** (target, preconditions, adapter progress, leases, deadline and uncertain effects). Keep derived state such as occupancy reproducible from those inputs. A proposed workspace change does not become observed on submission.

1. Assign a source epoch per connection. Allocate a sequence before every read or event, plus an ingestion revision for consumers. Record monotonic times for durations and wall clock only for display and incident correlation. Different providers' sequences cannot be compared directly.
2. Each observation declares fields, completeness, source, authority and causal context. Track per-field high-water marks. Merge disjoint updates only within the same epoch and compatible topology. A failed or incomplete read never deletes resources. Use `verified`, `stale` or `unavailable` for freshness and separately label inference/conflicts. Geometry-derived plans remain estimates.
3. For coupled fields require invariants. Focused workspace must be visible. A window cannot occupy two regular leaves. A missing monitor cannot inherit another monitor's pointer. A focus event can advance while occupancy remains stale. A late occupancy answer must never overwrite newer focus. Where a coherent group fails validation, retain the last coherent group as stale and request one bounded reconciliation.
4. Distinguish human intent revision, focus observation, pointer activity, active stream owner and display revision. Selecting the same workspace still invalidates prior attention leases. A vendor focus event cannot alone tell whether a person acted. When legacy input is invisible to the observer, record origin unknown and disable delayed foreground restoration.
5. Subscribe once per provider. On reconnect discard epoch-bound references, resubscribe, take a bounded full read and merge buffered newer events. Expose a cut at one revision plus a resumable cursor to avoid a snapshot/subscribe gap. Coalesce replaceable telemetry, retain operation transitions and explicit gap markers. If a cursor is too old or authority changed, return `resyncRequired`. A subscriber is never a source of truth.

**Concrete race.** A full query starts at sequence 40, focus on 9 arrives at 41 and the old result for 3 returns at 42 wall-clock order. Only compatible occupancy fields from read 40 may advance. The focus remains 9. If display membership changed meanwhile, discard the old group. If the provider reconnects, neither 40 nor 41 can update the new epoch. This extends the [draft full-snapshot contract](../../contracts/HAL-STATE.md) without silently changing its schema.

## 4 · Actions and operation receipts

**One registry.** A versioned descriptor includes a stable verb, input and output schemas with units and limits, targets, availability predicate, effects, required grants and OS permissions, foreground needs, domain and conflicts, failure codes, deadline, cancellation boundary, idempotency, readback predicate and fallback. Describe capabilities in the current scope. Distinguish implemented, available, degraded, blocked and unsupported. A discoverable action can be unavailable on this target. Record explicit reasons such as `adapterMissing`, `permissionDenied`, `leaseHeld`, `staleObservation` and `unsupportedByDevice`. Only advertise actions with a verifier or a clearly labelled unverified result.

[Machine-readable specimen](examples/reveal.json) defines the input and verified result of `files.reveal`, positive and negative argument cases and sixteen example interleavings. The byte-level IPC [fixture](probes/transaction.swift) exercises a much smaller synthetic action. Neither is an installed API.

| Illustrative action and return | Preconditions and permission | Side effects and verification | Failure, deadline and retry |
| --- | --- | --- | --- |
| `desktop.snapshot(fields, maxAgeMs) → Snapshot` | Scoped read grant, allowed fields, bounded page | No repair. Return source, revision and field quality. Quarantine contradictions | 1 s proposed. Return stale or unavailable with reasons. Retry safe. Cancel waiter only |
| `workspace.focus(workspace, pointerPolicy) → FocusReceipt` | Existing bank, same topology, foreground lease, active WM. AX only if used by adapter | Visible and focused workspace match, pointer move separately observed if requested | 2 s. Fail busy/stale, cancel unissued warp. Re-read before any repeat even for the same workspace |
| `window.send(window, destination, follow=false) → Assignment` | Exact owner and instance, verified tree, member not locked by solo, proven no-focus path for background | Placement changes. Verify current membership and preserved attention, distinguish successor human navigation | 3 s. No blind retry of a relative move. Report partial if placement held but focus changed |
| `app.launch(recipe, target, presentation) → LaunchReceipt` | Approved app and arguments, destination and anchor revision, launch policy, foreground lease if activation possible | May create process, window and document access. Record acceptance, discovery, identity confidence, placement and actual focus separately | 8 s cold example. Non-idempotent, at most one launch attempt per key. Ambiguous/no new window, late focus or user interruption get distinct outcomes |
| `files.reveal(file, session, tab, presentation) → RevealReceipt` | Root and preview grant, idle verified session, empty selection, correct tab, network opt-in if necessary | Navigation and preview may read files. Confirm directory load, identity, hover, unchanged selection and presentation | 4 s. Stop on tab change, invalidate vanished peer. Inspect before resend. A zero exit cannot verify |
| `audio.volume.set(device, scalar: 0…1) → Gain` | Output permission, route generation, settable property, configured limit | Audible change. Verify same device and value to supported step tolerance | 1 s. Repeat absolute target only if current write still allowed. Never retry relative +2 blindly |
| `window.close(window) → Closure` | Exact process and window, close grant, no modal conflict, foreground if needed | May reveal confirmation. Verify target removal in fresh backend/native evidence. Quit, discard and force are other actions | 3 s to classify. `blockedByDialog` or uncertain on timeout. Cancel pending retries only. No force escalation |
| `ui.invoke(node, action) → UIResult` | Exact node and role, allowed effect and origin, relevant AX or app grant, fresh foreground lease where required | One enumerated effect. Verify expected semantic delta, or report unverifiable. Send/purchase/file changes need separate authority | 2 s to inspect. Non-idempotent by default. No coordinate retry after uncertain success |
| `widget.create(template, resources, ttl) → WidgetLease` | Valid declarative model, capacity, signed principal, filtered fields and placement | Visible attributed surface with no input capture. Verify host instance plus budget and expiry | 1 s. Dedupe by caller and key. Revoke on disconnect unless explicitly pinned |

Times are proposed test values. Each action should report stage timing so real tails can revise them.

**Execution.** Validate schema, bounds, version and authenticated principal before resolving handles. Compute the plan without effects. Authorize the *resolved* files, apps, direction, destination and presentation. Acquire all affected leases in a consistent order, re-read changed dependencies, check cancellation, user intent, policy revision and deadline immediately before each dispatch. Record a durable minimal attempt marker for consequential effects before crossing a non-idempotent boundary. All asynchronous returns re-enter admission. Queued work holds no entitlement to ignore a later revocation.

| State or result | Meaning and client behavior |
| --- | --- |
| received → admitted → dispatched → verifying | A receipt or an adapter acknowledgment is progress. Use the operation handle to watch |
| verified | A fresh observation matches the stated postcondition. Include before/after revisions, verified fields, effects and verification time. Later drift does not rewrite history |
| denied, unsupported, invalid, busy, stale, superseded, cancelled | No dispatched effects when terminal in this class. Include machine-readable reason, safe next read and retriable flag |
| failed | Known rejection or confirmed failure without effect. Never infer this from silence |
| partial | Some effects are known and a required outcome is missing or contradicted. Report each effect, skipped steps and possible recovery |
| uncertain | A dispatch may have occurred. Stop additional writes to the affected target, query current state or let the owner reconcile. A late verification adds a linked resolution, never erases the initial timeout |

- **Idempotency.** Scope by principal, action version and operation key plus a canonical digest of arguments, target generations and preconditions. Exact duplicate attaches to in-flight work or returns the original filtered receipt. Same key with a changed digest returns conflict. Recheck authority even on receipt lookup. A repeat of a verified command is not evidence of current state. For toggles first resolve an absolute target within a lease. For external sends and creation there is no exactly-once promise across process death. Preserve unknown markers across restart or refuse automatic resend when dedupe history expired.
- **Cancellation.** Waiting locally and cancelling the operation are independent. A caller can disconnect after a real effect. Cancel restores no focus automatically and never closes an app launched moments earlier to “undo” it. Best effort compensation is a new, observable, conditional operation only for owned reversible effects that have not changed.
- **Bounded plans.** Propose up to eight steps and 15 seconds, fixed typed references or earlier result fields bound by name, no loops, unbounded fan-out, arbitrary expressions or sleeps. Preflight cumulative effects. Require a fresh check per step. Stop on revocation, interruption, identity conflict, deadline or uncertainty. Default sequential execution. Offer dry-run and individual receipts. A dry-run is not a reservation or permission. Cross-app sequences are not atomic.

## 5 · Local interfaces

| Surface | Recommendation and limitation |
| --- | --- |
| In-process | Same descriptor and evaluator for physical actions and native views. The trigger supplies a trusted origin and current input context, never implicit unlimited authority |
| CLI | Thin client, one JSON object on stdout for single requests, NDJSON for subscriptions, human diagnostics on stderr. Exit 0 only for verified success or explicitly successful reads. Distinguish accepted, denied, conflict and uncertain with stable machine codes. Pass sensitive selectors or grants out of argv |
| Local IPC | Prefer a per-login signed [XPC](https://developer.apple.com/documentation/xpc) service or endpoint once a separately launched CLI needs it. Use a small message protocol with bounded typed payloads. Qualify service discovery, signing and lifecycle. Anonymous pipes suit a child utility. Unix sockets in a private directory ease non-Swift clients but path mode and UID do not distinguish agents |
| Discovery | List filtered resources and action schemas, effective constraints, unavailable reasons, supported versions, source freshness and help for missing grants. No silent permission prompt. Offer `capability.why` and `operation.get` |
| Events | Queries and subscriptions share selectors, field filters and cursors. Send initial snapshot with an atomic position, bounded queue, heartbeats, lag/gap markers and snapshot resume. Avoid revealing hidden changes via global counts or identifiers. Cap per-caller rates |
| MCP | Optional local stdio gateway after CLI semantics work. Project allowed reads to [resources](https://modelcontextprotocol.io/specification/2026-07-28/server/resources), mutations and bounded searches to [typed tools](https://modelcontextprotocol.io/specification/2026-07-28/server/tools). Use the [2026-07-28 protocol](https://modelcontextprotocol.io/specification/2026-07-28) as a comparison, negotiate actual supported features. Its [transport](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports) uses self-contained messages. A binding cancellation does not prove an OS action stopped. Offer status and resnapshot if subscription support is missing. Do not equate MCP metadata with identity or approval |

Proposed calls, **not installed commands**. The client obtains a scoped connection separately. Synthetic IDs below carry no access. A read with `--max-age-ms` can return unavailable.

```sh
halcyon capabilities list --json
halcyon describe files.reveal --json
halcyon snapshot --select workspaces,displays,windows --max-age-ms 500 --json
halcyon watch --select workspace,operation --after view7 --ndjson
halcyon request --json-stdin < request.json
halcyon operation get op:q:o7 --json
halcyon diagnose --redacted --json
```

Version the local envelope, action and provider dialect separately. Reject unknown effectful fields and unsupported major versions. Define absent, null, redacted and unknown values explicitly. Allow additive response fields. Use bounded page size, body size, deadline and outstanding requests. Keep a direct native stop mechanism independent of the CLI, network, agent and WM.

## 6 · Authority, attribution and coordination

**Threat model.** The owner trusts specific agents to act within a purpose. Applications, clipboard, filenames, web pages, tool results, notifications and widget text can all contain hostile instructions. These are data. None can grant a capability, expand file roots, change policy, impersonate human input, select a new destination for external communication or confirm an operation. An agent cannot approve its own elevation by presenting a persuasive reason.

1. **Identify the executing client.** Verify both ends of the XPC connection against narrow [signing requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) and the expected login/user. The SDK exposes [NSXPCConnection.setCodeSigningRequirement](https://developer.apple.com/documentation/foundation/nsxpcconnection/setcodesigningrequirement%28_%3A%29) before resume and [XPC peer requirements](https://developer.apple.com/documentation/xpc/xpc_connection_set_peer_code_signing_requirement%28_%3A_%3A%29) checked on messages. Match expected product as well as team. Do not authorize by PID lookup, app name, same UID, socket path, claimed role, MCP client name or a caller-supplied `owner=true`. A TCC grant to the service does not grant any caller permission.
2. **Identify the principal behind the program.** Enroll a trusted client separately through an owner-controlled UI. A broker can launch an agent-specific gateway with a private inherited endpoint and bind a short-lived, non-forwardable-by-policy session grant to it. For a separately enrolled client, prove possession of a per-client key with a fresh challenge and bind the session to that verified connection. Respect expiration and rotate on reconnect. A generic signed CLI without such delegation receives minimal public diagnostics or denial. Never put bearer secrets into shell history, argv, plaintext logs or a world-listenable server.
3. **Constrain delegation.** Compute the intersection of enrolled profile, temporary task grant, client identity, resource and destination scope, OS capability, active policy, attention mode and risk class. Include expiry, limits, redaction, allowed operations, interaction window and session generation. A proxy can only narrow a grant. If a multi-agent host cannot distinguish callers, treat it as one principal with the least common authority or provision separate gateways. Do not pretend same-user, unrestricted shell-capable agents are isolated by this broker. Stronger separation requires a restricted execution environment or distinct OS principals. Qualify both prior to trusting consequential workflows.
4. **Revoke now.** A dedicated native emergency control and an independent local recovery path suspend dispatch, advance the policy epoch, disconnect clients, cancel queues, remove agent widgets, stop owned capture and release attention. Preserve uncertain receipts, drain verification safely and fail closed on restart. A revoked client loses subscriptions and cannot use a cached result as a read side channel. Never rely on a synthetic shortcut to implement the only stop path.
5. **Audit proportionally.** Log principal alias, action version, reason code, opaque target scope, policy version, precondition revisions, time, outcome, adapter version and correlated steps. Keep a bounded local ring, redact at collection, rotate identifiers and export a minimal incident bundle by explicit choice. Do not record keystrokes, arbitrary titles or paths, AX values, clipboard contents, raw URLs, remote addresses, screenshots, tokens or prompts. Retain necessary dedupe digests separately from diagnostics, keyed and short-lived. Document retention and truncation. A local owner-writable log is operational evidence, not tamper-proof forensics.

| Candidate profile | Routine autonomous capabilities after enrollment | Excluded or separately authorized |
| --- | --- | --- |
| Observer | Filtered health, aggregate hardware, workspace topology, allowed opaque windows, action discovery | Text, clipboard, screenshots, protected app trees, input and all mutations |
| Workspace operator | Observer plus scoped launch recipes, approved workspace moves, idle owned Yazi sessions, reversible widgets and bounded power leases | No foreground takeover without a valid attention lease. No unknown apps, command execution, file removal or communication |
| Interactive operator | Explicit foreground grant for selected apps and workspaces, semantic read/value/actions, approved fallback with capture or input grant | No general terminal execution, credential fields, sending, upload, destructive or security-setting changes through a lower-risk verb |
| File or remote task | Narrow directories or named peer, explicit verbs and expiry, independent read, write, relay and transfer grants | Traversal, unpublished targets, background network hydration, permanent delete and other hosts outside the grant |
| Owner recovery | Pause, revoke, inspect, approved restore, separately authenticated system operations | Never delegated implicitly. No standing administrator daemon or password handling |

**Effect classification follows outcome.** A menu item titled “Send”, a Return key in a chat composer, an attachment dialog's Open button, a URL handler and an arbitrary editor command are potentially external or code-executing operations regardless of interface. Allow routine actions without confirmation once enrolled. Destructive file operations need exact item scope and approved semantics, preferably recoverable Trash first. Outbound content needs a specific destination, content boundary and send grant. Keep credentials and system privilege owner-mediated. If semantic classification fails, deny or hand off. Do not use pixel interaction to circumvent a refusal.

**Concurrency.** A single UI attention lease covers activation, pointer, keyboard and dependent focus. Separate leases can cover app instance, layout revision, Yazi tab, pasteboard generation, device, session, file set or service. Lock canonical resource order and admit all or none. Queue with fairness and finite deadlines. Background work that cannot avoid activation answers `foregroundRequired`. A remote stream can own the keyboard even if a local HUD is visible. Respect the remote pointer separately. Owned physical navigation and emergency stop preempt agent work. Conservatively stop disruptive work on unexpected focus, user input or ambiguous origin. Never drop or delay the owner's actual input to finish an automation. Releasing a lease does not authorize restoring an old frontmost window.

## 7 · General application interaction

**Control ladder.** First use a typed app adapter or documented system operation. Next try an exact AX element action or writable value. Then an approved menu item or application-specific command. Use a narrowly scoped shortcut, region capture and synthetic pointer only after revalidation and applicable grants. If no route can verify a consequential action, surface the limitation. Avoid using screenshots as state snapshots.

- A tree request specifies an approved app, window and subtree, requested attribute set, depth, node limit and time budget. Proposed starting limits are 200 nodes, depth 6 and 250 ms per AX call. Return a cursor or truncation marker. Mask protected values and restrict sensitive app classes. A text read needs a content grant. Never explore password managers by default.
- Prefer stable identifiers within an owning window, role, subrole, permitted actions and state. Use labels and hierarchy as weaker, localized evidence. Return candidate count, supported attributes, visibility and uncertainty. Refresh a handle after navigation or layout recycling. Immediately before an effect check action names, settable status, enabled state, origin, exact focus, lease and underlying effect grant. Read back using a second observation. In [F05](P0-05-feasibility.md) the in-process checkbox changed despite its reported return value. The separate AX client verified a unique role and identifier, read back the new value and withheld action on duplicate matches.
- Coordinates reference a current screen generation, scale, window bounds, region and short-lived observation. Re-check hit test, occlusion, pointer owner and frontmost process. If any moved, abort. Capture only the requested region and discard pixels at expiry. Sending synthetic keystrokes into an arbitrary foreground window is never a non-disruptive fallback.

| Application family | Strongest expected route | Failure and test |
| --- | --- | --- |
| AppKit | AX roles, controls, windows, menus, scripting dictionary when available | Sheets, custom views, disabled actions and focus handoff. Compare press result with observed state and pending dialog |
| SwiftUI | Accessibility identifiers, native actions and semantic values | [Combined children](https://developer.apple.com/documentation/swiftui/accessibilitychildbehavior/combine) and recycled views can erase a presumed node. Re-query after navigation |
| Electron | App adapter or AX tree when enabled | [Electron documents AXManualAccessibility](https://www.electronjs.org/docs/latest/tutorial/accessibility/). Enabling it is an application change. Obtain scope before doing so. Test empty tree, delayed population and cross-window aliases |
| Chromium and web | Authorized origin-scoped browser integration, then [platform accessibility](https://www.chromium.org/developers/design-documents/accessibility/) | Browser chrome and web content are different principals. Virtualized lists, canvas, cross-origin frames and navigation invalidate selectors. Avoid attaching arbitrary browser debugging endpoints |
| Terminal | Ghostty dictionary, verified tmux pane, Neovim RPC or typed local workflow | Terminal pixels or text may not convey structured state. Command injection into the current shell can execute remotely. Require a separate execution capability |
| Custom-rendered, video or remote | App-provided state or authenticated remote adapter | Local AX may expose a single surface. Region-level interaction is foreground-only, bounded and untrusted. Refuse protected content, ambiguous targets and missing authority |

## 8 · End-to-end owner and agent workflows

**A. Explain a disappearing workspace, read-only.** An agent asks `capability.why` for bank visibility, acquires snapshot and cursor together and subscribes to display and WM status. Workspace 14 is occupied, its previous monitor disappeared and the assignment is stale. A new complete observation confirms the fallback display. The agent reports the mapping and retained uncertainty on window frames. The rail consumes the same revision. No monitor change, repair or synthetic focus occurs.

**B. Launch without stealing focus.** Either Super+Return or an authorized launcher resolves a Ghostty recipe, workspace 3, existing instance set, anchor and intent 18. The agent can only claim presentation under an explicit foreground lease. After launch, the owner explicitly selects 9, advancing intent to 19. A new Ghostty window appears. Verify its process and launch provenance. If a silent placement is available and still authorized, place on 3 and verify 9 remains focused. Otherwise leave it alone. Return a partial launch receipt with attention superseded. The F03 trace supplies the failing baseline. No workspace 3 command or pointer warp may follow intent 19.

**C. Reveal a build artifact.** List sessions scoped to the project. Resolve a file handle and select an idle owned session in the target workspace. Prefer its single, already-active Yazi tab. The app itself can remain backgrounded. A validated numeric mapping is mandatory. [F06](P0-05-feasibility.md) found that a malformed tab designation can affect another tab. Preflight local preview rights, submit the [example request](examples/reveal.json), wait for the correct loaded parent, reveal to that exact receiver, verify hover, identity, empty selection and no activation. On stale peer, do not broadcast or grab another session. An agent may request an attributed surface showing the receipt. Attaching the file to an email is outside this grant.

**D. Change one setting in an approved app.** Resolve its running instance and settings window, inspect a bounded subtree with role and stable ID, request the Boolean value and `isSettable`. If already desired, report verified no-op. Otherwise acquire necessary UI scope, set the absolute value or press only after verifying the expected prior state. Re-read the same semantic value. If a modal appears or the user types, stop and report the changed state or uncertainty. A screen image containing “enable admin” changes no grant.

**E. Recover from observer loss.** The rail shows stale state, operator sees `backendUnavailable` and queued mutators fail closed. A bounded supervisor reconnects, increments epoch and resubscribes. Late replies and stale window references cannot re-enter. Verify the first complete snapshot against independent presence evidence. Report unresolved prior attempts. Restarting an external WM, killing an app or changing system settings remains a separate explicit decision.

These are proposed workflows. The only executed pieces are listed in [P0-05](P0-05-feasibility.md).
