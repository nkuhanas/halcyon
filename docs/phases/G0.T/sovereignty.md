# Capability and sovereignty matrix · G0.T revision

[Original C01–C74, APIs, alternatives, value, cost, risk, rollback, agent access and confidence](../../discovery/P0-02-sovereignty.md) · [Baseline](../../discovery/P0-01-behavior.md) · [Platform](../../discovery/platform.md) · [Gates](roadmap.md)

Read like-numbered rows together. This revision replaces the old **target and sequencing** columns wherever they differ. Preserve P0 evidence and implementation references at `97f47e4eea46ea464454a1b06d1cbeb2267f2162`. Current means the owner's stack. Halcyon has no production authority. S0 is system-constrained, S1 delegated, S2 operationally integrated, S3 maintained derivative and S4 owned. A dash means no established facility. A system primitive can remain S0 while the policy becomes S4. S2 requires managed configuration, invocation, version qualification, lifecycle and diagnostics. A CLI call alone is insufficient.

**Immediate decision** for every row is to leave production as it is. Only investigation is active. R numbers identify the earliest intended evidence or transfer, with explicit permission still required. R1 observes. S4 denotes value in coordinated releases and independent semantics even without a measured defect. Each move must pass the [handoff protocol](roadmap.md). Long-term goals never give two components concurrent write access.

## Current to transition to mature

| Capability | Current | Transition | Mature direction | Qualification or fallback |
| --- | --- | --- | --- | --- |
| C01 WM engine | S1 AeroSpace | R1 reads, S2 managed transition | S3–S4 | R8 replace only with verified recovery. AeroSpace remains rollback |
| C02 Derivative | S1 same vendor | R8 isolated challenger | S3 option | Maintain signed patch set and license record or stop trial |
| C03 Native execution | S1 same vendor | R7 shadow, R8 isolated | S4 preferred route | AX/CG identity, recovery and compatibility before sole writer |
| C04 Window identity | S4 script joins | R1 generation graph | S4 | Invalidate ambiguous or reused aliases |
| C05 Banks and topology | S4 generated map | R1 observed binding | S4 | Preserve two × ten and single-monitor fallback, allow new spaces |
| C06 Switch and send | S4 helpers | R7 replay | S4 | Keep existing binding receiver until atomic handoff |
| C07 Layout engine | S4 shell and Ruby | R7 deterministic planner | S4 | Minima, degeneracy and identity-safe restoration |
| C08 Geometry and movement | S4 over S1 WM | R7 intent, R8 writer | S4 policy, S3–S4 actuator | Check each effect and stop on conflict |
| C09 Focus and pointer | S4 hooks | R4 arbitration | S4 | Separate logical cursor and global lease |
| C10 Solo and arrival | S4 files | R7 mask and journal | S4 | Rebuild by identity, never force late focus |
| C11 Local fullscreen and float | S1 WM | S2 controls | S4 semantics | Keep native fullscreen exceptions and recoverable geometry |
| C12 Native Spaces and compositor | S0 | S0 | S0 | Use logical spaces. No protected modifications |
| C13 App/process inspection | S4 lists | R1 partial, R5 providers | S4 | Scope and redact, reject PID reuse |
| C14 Launch and placement | S4 launcher | R4 Ghostty case | S4 | Separate placement and attention verification |
| C15 Close, quit, force | S4 helper | R9 distinct actions | S4 | Explicit exceptional profile, no automatic escalation |
| C16 Park and restore | S4 markers | R4 model | S4 | Drop invalid restoration candidates |
| C17 Browser, mail, IDE | S1 | S1 adapters | S1 apps, S4 policy | Preserve ordinary browsing and application exceptions |
| C18 Firefox PWA infrastructure | S2 wrappers | R9 inventory and redirect | Retired | Migrate route by route. Keep profiles and rollback records |
| C19 Key roles and exceptions | S4 Ruby | Preserve generator | S4 | Compare physical keyboard and application matrix |
| C20 HID grab and injection engine | S1 Karabiner | S2 initial integration | S2 initially | R9 verify device health, updates and rescue bypass. No driver project |
| C21 F-key receiver | S1 WM | Retain F13–F20 | S4 semantics | Qualify every chord and exclusive binding transfer |
| C22 Layer and input health | S1 EventViewer, variables | R5 S2 adapter | S4 diagnostics | Do not log keys. Preserve native recovery |
| C23 Mouse profiles | S1 LinearMouse | S2 engine, S4 policy | Investigate S3–S4 engine | R9 reconcile exact devices, trackpad exceptions, sign and undo |
| C24 Moonlight transport | S1 | S1 | S1 | Retain stream engine |
| C25 Session keyboard | S4 wrapper | R9 ownership model | S4 | Revoke global input on conflict. Test disconnect |
| C26 SSH, Mosh and tmux | S4 over S1 | Remote registry trial | S4 orchestration | Execution stays in tmux. Distinguish PTY paths and structured channels |
| C27 Authentication | S1 tools, S0 trust | Existing custody | S4 grants over S0–S1 | No agent access to raw credentials by default |
| C28 File manager engine | S1 Yazi | R3 qualified S2 | S2 | Version-pair ya/Yazi and qualify DDS failure |
| C29 Session targeting | — | R3 isolated DDS | S4 | Bind generation and tab, reject ambiguity |
| C30 Open and reveal | S4 selector | R3 targeted reveal | S4 | Verify directory and hovered file, leave failed session intact |
| C31 Directory handoff | S0 Launch Services | Explicit client first | S4 receiver over S0 | Permit opt-in handler only after backup and restoration proof |
| C32 Finder-directed operations | S0 | Selective routing | S4 supported routes, S0 exceptions | Native fallback for app-specific Finder requirements |
| C33 Native panels | S0 | S0 | S0 | No global replacement of protected dialogs |
| C34 Chooser mediation | S4 browser picker | R9 supported adapters | S4 | Disable unsupported adapter and use panel |
| C35 Openers and associations | S4 rules | Audit drift first | S4 over S0 | Reconcile live overrides, no silent reassignment |
| C36 Pasteboard and drag | S4 bridge, S0 storage | R9 typed URLs | S4 policy | Check change count, no blind clipboard restoration |
| C37 Trash and mutation | S1 Yazi over S0 | R9 separate grant | S4 policy | Recoverable trash first. Permanent delete exceptional |
| C38 Volumes and mounts | S0 plus S1 clients | R5 availability | S4 policy | Scope URLs to mount generation, bound offline reads |
| C39 Ghostty and Neovim | S1 | S1–S2 terminal | S1–S2 engines | Address supported surfaces only, no emulator fork |
| C40 Editing handoff | S4 openers | R3/R4 adapters | S4 | Preserve editor exceptions and quoted paths |

### System and presentation

| Capability | Current | Transition | Mature direction | Qualification or fallback |
| --- | --- | --- | --- | --- |
| C41 Scaling and refresh | S0 | R5 read | S4 plan over S0 | Revocable mode change with safe timeout |
| C42 Brightness | S0 hardware | Optional S1 provider | S4 policy over supported devices | Skip inaccessible controls and keep system settings |
| C43 Rail rendering | S1 SketchyBar | R5 shared state, R6 shadow | S4 | Retire SketchyBar after interaction, crash and frame parity |
| C44 Telemetry and workspace data | S4 plugins | R5 single providers | S4 | Compare counters and age, retain native utility fallback |
| C45 HUD, panel, palette | S4 partial | R6 nonactivating surfaces | S4 | Inspect focus and dismissal before promotion |
| C46 Agent widgets | — | R6 declarative trial | S4 | Scope, limits and expiry. Disable renderer independently |
| C47 Notifications | S2 ntfy | R5 local attention | S4 policy over S0–S2 | External sends distinct from local notices |
| C48 Appearance | S4 scripts | R9 profiles | S4 supported presentation | Roll back only settings actually changed |
| C49 Stills and region | S4 scripts | Synthetic pixels then opt-in | S4 | Verify target, save and clipboard separately |
| C50 Recording and GIF | S4 over S1 tools | R9 bounded pipeline | S4 orchestration | Verify start/stop, save and cleanup. Keep converter fallback |
| C51 OBS and USB video | S1 | S1 | S1 | Explicit integration, no replacement |
| C52 Output volume | S4 mixed calls | R5 reads | S4 | Detect fixed-volume devices and route changes |
| C53 Audio routing | S0 defaults | R9 device policy | S4 over S0 | Preserve user choice and observe actual output |
| C54 App audio | S1 app controls | S1 initially | S4 supported policy | No universal mixer assumption |
| C55 Temporary sleep assertions | S4 launchd helpers | R9 IOPM adapter | S4 | Lease assertions and release on expiry |
| C56 Sleep and lid | S0 with S4 toggle | Preserve defaults | S4 policy over S0 | Never force unsupported clamshell behavior or drift |
| C57 Battery and charging | S4 reads | R5 IOKit | S4 telemetry | Handle absent batteries, unknown charge limits |
| C58 Fans and charge caps | S0 firmware | S0 | S0 | Explain unsupported writes |
| C59 CPU, memory and storage | S4 plugins | R5 providers | S4 | Validate meanings of pressure, free storage and caches |
| C60 GPU, thermals and sensors | S4 partial | R5 gated reads | S4 telemetry | Unsupported counters yield unavailable |
| C61 Interfaces, DNS, health | S4 probes | R5 system events | S4 | Separate interface readiness, DNS and actual reachability |
| C62 VPN and Tailscale | S1 | S1–S2 | S1–S2 infrastructure | Remain operable outside Halcyon |
| C63 Exit nodes and routes | S4 scripts | R9 policy | S4 | Preserve management path, verify actual egress with consent |
| C64 Network settings | S0 admin | Read and propose | S4 policy over S0 | No silent privileged settings or broken remote recovery |
| C65 Login, wake and readiness | S4 hooks | Explicit foreground runtime | S4 | Retry by dependency, no permanent login job at G0.T or R1 |
| C66 Install, config, recovery | S4 distributed scripts | One release inventory | S4 | Promote and roll back a compatible version set |
| C67 Services, lock, restart | S0 | Observe transitions | S4 coordination over S0 | Revoke control on console change |
| C68 Semantic app interaction | S4 narrow | R9 per-app adapters | S4 | Isolate blocks and verify advertised action effects |
| C69 Visual and synthesized input | S4 picker | Gated fallback | S4 | Human preemption, target check and no broad capture by default |
| C70 Registry, IPC, CLI, MCP | — | R1 reads, R2 coordination | S4 | One authority, client-scoped discovery and receipts |
| C71 Incident replay | — | R1 synthetic records | S4 | Deterministic replay with redacted provenance |
| C72 Task scenes | — | R2 session inventory | S4 | Re-resolve components, never revive stale authority |
| C73 Contention | — | R1 replay, R2 grants | S4 | Global preemption independent of allocation |
| C74 Permission and drift | — | R1 health reasons | S4 | Explain unavailable. No automatic expansion |

## Additional capability evidence

Cost is engineering and recurring maintenance, L/M/H. Confidence distinguishes isolated measurements (M) from source-only or architectural work (L). H means high confidence in a narrow observed mechanism. The [graphics study](graphics.md), [remote study](remote.md), [budgets](budgets.md) and [architecture](architecture.md) define the detailed protocols, tests and boundaries. S4 applies to the product mechanism above the named dependencies.

| Capability | Current → transition → mature | Mechanism and alternative | Agent value and access | Cost | Risk, exit and evidence still due |
| --- | --- | --- | --- | --- | --- |
| C75 Physical display allocation | S0 OS → read inventory → S4 | CG topology and leases or workspace-only grouping | High, request/inspect/release a scoped allocation | H/H | Display removal can rearrange owner windows. Suspend and reconcile. M, live docking |
| C76 Virtual display lifecycle | — → isolated private provider → S4 adapter | CGVirtualDisplay or VM graphics | High for unsupervised visual work if qualified | H/H | Private compatibility, no independent seat. Disable, fall back to offscreen. L, actual creation and loss |
| C77 Dynamic workspaces | S4 fixed policy → shadow → S4 | Logical IDs, role map and per-allocation bank or static owner bank | High, address by stable scope | M/M | Reject slot collision, return to two banks. M, overflow and recovery |
| C78 Background interaction | S0 shared input → hidden AX probes → S4 arbitration | App API, AX, virtual cursor, foreground fallback | High, avoid disrupting owner | H/H | Activation or dialogs. Refuse/serialize and release. M, app matrix |
| C79 Render and capture leases | S0 GPU/TCC → synthetic → S4 | Metal-backed output and ScreenCaptureKit filter or app export | High, verifiable evidence by grant | H/H | Foreign pixels, memory and bandwidth. Withhold on ambiguity. M, live filtered capture |
| C80 Concurrent compute | S0 scheduler → measured quotas → S4 budgets | Per-task attribution, limits, admission, cancellation or guest | High, prevent starvation of interactive work | M/H | External jobs may escape accounting. Cap within broker or stop issuing. L, sustained contention |
| C81 Remote bridge | S1 SSH/tailnet → offline pipe → S4 orchestration | OpenSSH fixed stdio over tailnet or Mac-initiated pinned channel | High, remote use without public listener | H/H | Shell bypass and loss. Revoke grants, disable bridge. L, end-to-end remote auth |
| C82 Agent delegation | — → fixture → S4 | Scoped identities, policy version, operation journal or local only | High, autonomous routine operations | H/H | Confused deputy. Revoke, reconcile pending effects. L, independent subject enrollment |
| C83 Session registry | S4 wrappers over S1 tmux → sidecar → S4 | Read-only tmux control, explicit registration or query on demand | High, discover and restore presentation | M/M | IDs recur, active pane may change. Leave tmux running. H for reuse, remote lifetime untested |
| C84 Decisions and attention | S1 app prompts → local queue → S4 | Signed task events and shell inbox or CLI | High, notify without stealing focus | M/M | Spoofing or duplicates. Require verifiable actor, expire. L, adversarial and usability tests |
| C85 Evidence transport | — → bounded chunks → S4 | Short-lived immutable artifacts or local-only report | High, scoped results without terminal logging | M/H | Bandwidth, leakage, stale grants. Expire and discard. M, real link and filter tests |
| C86 Isolated graphical session | S0 macOS → evaluate → S4 orchestration if justified | Virtualization.framework guest or dedicated remote host | Selective, stronger separation for input-heavy workflows | H/H | GPU/API mismatch and operating cost. Stop guest, use native read-only path. L, OS terms and GPU parity |
