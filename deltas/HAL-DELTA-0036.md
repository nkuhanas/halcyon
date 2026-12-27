# HAL-DELTA-0036 · D57 · Agent operations

- **Status:** in progress. Event triggers and ACP adapters are among the parts not built

**Owner decisions · 2026-12-19 Pacific**

Starting point `65ce2b249992b82b347a4bca9d445d681f9554c7`.
- **2026-12-18:** the owner set the cutover order: file handlers ([D55](HAL-DELTA-0034.md)), the launcher ([D56](HAL-DELTA-0035.md)), then remote sessions and CLI agents.
- **2026-12-19:** the owner asked what already exists for one command center over Tailscale, spanning many machines and many inference accounts. The owner then widened the scope to persistent identities, durable jobs, scheduling, capacity and standing maintenance.

The agent surveyed existing systems in the [spike](../docs/phases/Agents/spike.md) and asked questions in rounds. The [proposal](../docs/phases/Agents/README.md) describes the resulting design.

## Decisions

| Question | Owner decision |
| --- | --- |
| Command center | One, on the Mac only. No phone client |
| Machines | Detached daemons on hosts, so work continues without the Mac. Linux hosts (Arch, Debian including 13, Ubuntu) plus a macOS build for local inference on the planned M5 Max with 64 GB. No Windows |
| Boundary | Hard separation, for example a work Context on API keys. Separate config and credential folders under one Unix user. The boundary is named **Context** |
| Providers | Provider-agnostic: Claude, Codex, Gemini and others. The dotfiles `rw` stack is a reference only |
| Pools | Each Context pools its connected providers, and models are easy to switch. Switching is automatic, with a Settings toggle |
| Accounts | The owner signs in on each machine through the vendor's flow. Switching keeps its full scope, including several accounts from one vendor: each account is paid for or mandated for work, and Halcyon follows every limit a provider exposes or enforces |
| Background work | Each account names the machines allowed to run its background work, one by default. Interactive use is allowed anywhere |
| Operations | Persistent identities, durable jobs, scheduling and lifecycle, capacity-aware orchestration and standing maintenance. No intelligence layer and no reimplemented agent harnesses. The headless lifecycle is independent of the desktop and the WM |
| Method | Derive primitives from existing systems. No wholesale adoption and no chasing feature parity. Evaluate fit first |
| Topology | Each machine holds its own ledger. The Mac aggregates them and can send writes. A VPS is optional, as one more machine |
| Placement | A job lives and dies with its machine and is never moved. No dependencies across machines for now |
| Scopes | First class and the default. Each bubble of work with its own chain of provenance carries `SPEC.md`, `deltas/`, `AGENTS.md`, `CONTRIBUTING.md`, and local and remote git. The unit is named **scope** |
| Scope layout | Deltas at the root, named `YYYY-MM-DDTHH-MM-SSZ-slug.md`. Halcyon provides a delta template |
| Scope coverage | Not standardised. The agent assigned to a scope records its work there, and does not touch other scopes unless the owner explicitly asks |
| Nesting | None until sub-scoping is designed. Groups for display only are fine |
| Agent authority | Agents commit on a branch and draft deltas as proposals. They push or merge only where the scope's `CONTRIBUTING.md` allows. Owner decisions are written only from the owner's words |
| Halcyon's part | Templates, including the delta template; discovery; a check; and starting agents inside a scope |
| Scope locations | Linux: `/srv/halcyon/scopes/<slug>` and `/srv/halcyon/<hostname>`. macOS: `~/halcyon/scopes/<slug>` and `~/halcyon/<hostname>`. This Mac needs no machine scope yet |
| Context per scope | Each scope names exactly one Context |

**Corrections during review.**
- **Switching scope:** the agent first proposed narrowing automatic switching because of vendor terms (spike, F1). The owner kept the full scope, for the reasons in the Accounts row.
- **Scope locations:** the first locations, `/srv/scopes` and `~/projects`, were replaced on the same day by the `halcyon` roots.
- **Moving jobs:** the agent proposed moving jobs off an unreachable machine. The owner rejected it, because project work depends on its execution environment.

## Owner review · 2026-12-19

The owner reviewed this delta, the proposal and the spike, and agreed with the direction. Before the operations data model is committed, the owner asked for further semantics to be reconciled. The table condenses the owner's words. The [revised proposal](../docs/phases/Agents/README.md) answers them.

| Question | Owner decision |
| --- | --- |
| Kept | Machine-local ledgers, machine-bound jobs, the SSH topology, Contexts, scopes, native harnesses and an execution lifecycle independent of the desktop |
| Operators | The owner is not necessarily Halcyon's only operator, and may later delegate the same operational responsibilities to an agent. The authenticated principal issuing operations is distinct from the persistent execution identity assigned to a scope. An agent operating Halcyon may provision jobs, inspect several scopes, allocate resources and manage other execution environments. Reuse the existing delegation and action semantics where appropriate. The Mac is the only graphical command center, not the only source of commands |
| Intelligence | No intelligence or supervisory layer in Halcyon. Intelligence consumes the platform, and the platform owns deterministic operational semantics |
| Execution | Terminal coding agents are not the foundation for all execution. Keep provenance scope, execution target, working environment, job, attempt and session distinct. A worktree suits concurrent software work, but not necessarily machine maintenance, live infrastructure or graphical work. Prefer headless application runtimes where they exist. Graphical runners are not needed now, but no contract may preclude them. A session is an execution resource, not a kind of job |
| Guardrails | Halcyon is not in the guardrail business. It owns attribution, credential routing, lifecycle, provenance, observability and recovery, and imposes no universal opinion on what an agent may do to a system. Authority and unattended execution are configurable through the scope's operating policy. Preserve explicit owner decisions and the `CONTRIBUTING.md` semantics. Build no mediated-effect subsystem without a concrete operational requirement |
| Acceptance | A primary criterion: an entirely fresh agent can reconstruct an incident. That means what happened, when, why, under whose authority, against which revision, with what effects and how to recover. Native transcript pointers alone may not be durable evidence |
| Attempts | Replacing the account or the harness creates a new linked attempt with continuation context |
| Contexts | Separate config and credential homes under one Unix user stay the default. Describe them as strict routing and configuration separation, not OS-level isolation |
| Machine loss | Jobs stay bound to their machines, but their provenance and ledger history must not disappear with a machine. Backup and restore are separate from moving execution |
| Recovery | Specify runner adoption, uncertain effects, launch crash windows, fencing, ledger restoration and retry budgets for infrastructure failures |
| Capacity | Provider quotas shared across machines and interactive sessions are not authoritative local capacity. Keep the single background machine per account by default, and expose uncertainty |
| Performance | Deadline-driven wakeups fit the idle budget. Avoid unnecessary polling, rather than forbidding idle timers outright |
| Rollout | Keep the incremental rollout and immediate dogfooding. Scope tooling may proceed independently of these revisions. Build minimal Mac surfaces alongside each backend stage where practical |
| Language | Time-box Swift's Linux qualification. One language everywhere is not a requirement |
| Leanings | Qualify Claude and Codex before more adapters, make the reserve defaults configurable, allow one live attempt per job, and start with no preemption. Escalations stay on their machine and the Mac aggregates them |

The owner stated the last row as leanings, and the proposal uses them as defaults.

**Corrections from this review.**
- **Authority:** the first proposal had a fixed authority ladder, required approval for every production change, and planned mediated pushes. The revision replaces all three with a per-scope operating policy.
- **Switching:** the first proposal switched accounts inside an attempt. The revision makes each switch a new, linked attempt.
- **Sessions:** the first proposal treated a session as a kind of job. The revision treats sessions as execution resources.

## Owner answers on the revision · 2026-12-19

| Question | Owner decision |
| --- | --- |
| Evidence redaction | Don't redact. Everything is within the owner's network, so a breach threatens the owner's operational security whether or not anything was redacted. Remove "redacted" from HAL-07 |
| Delta status | `proposed` is for deltas still being drafted with the owner. Other statuses, such as in progress or applied, are fine. A delta an agent wrote and is already implementing is no longer a draft |
| Mac mirror | The Mac mirrors everything |

## Owner answers for the full build · 2026-12-20

The owner asked for one implementation of the rest, dogfooded on this Mac alone while the other machines are offline, together with moving the existing projects into Halcyon scopes.

| Question | Owner decision |
| --- | --- |
| What to build | Everything recommended: daemon, sessions, headless jobs, capacity, evidence and the Mac surfaces, plus agent operators with delegations and grants from the CLI. Linux builds and event triggers wait |
| Contexts | Everything on this Mac is personal |
| Accounts | `~/.claude` and `~/.codex` join the personal Context in place. Other accounts are set up later |
| Which projects | The agent chooses |
| Migration | No remnants in `~/projects` and no backwards compatibility. The layout change is fine. The agent may move what it needs to, with the owner's approval |
| Halcyon's deltas | Move to `deltas/` and keep the numbered names as history. New deltas use timestamps |
| Machine scope | Create it now |
| Installs | `halcyond` and the Halcyon tmux server as LaunchAgents, and `halcyon` in `~/.local/bin` |
| Live trials | Small real Claude and Codex attempts with the owner's accounts are allowed |

## Stage 1 · scope tooling

Built on 2026-12-19, under the owner's words "Scope tooling can proceed independently of these revisions".

**Commands.** `halcyon context new | list` and `halcyon scope new | list | check | assign | unassign`. They run through `tools/apps.sh context …` and `tools/apps.sh scope …`, from a fresh release build, in the caller's folder.

**Package.** The pure `Scopes` package holds the templates, discovery, the Context registry, the check and creation.
- The Context registry is `~/Library/Application Support/Halcyon/Agents/contexts/<id>.json`, one file per Context. A rewrite keeps every field the package doesn't know.
- Git runs only in the CLI, with the caller's environment, so the owner's identity and commit signing apply.
- `scope new` builds the scope in a hidden sibling folder and moves it into place only after the first commit. It never creates a remote repository and never pushes.

**Launcher.** The `@` prefix lists scopes with their Context and folder. Enter opens a terminal in the chosen scope.

**This Mac.** Halcyon's machine settings, outside Git, read `~/projects` as an extra root (decision 21).

**Verification.**

| Check | Covers |
| --- | --- |
| `halcyon-scope-check` | Temporary homes and git with no system or global config. Two Contexts. A failed commit leaves nothing behind. Legacy layouts, nested scopes and worktrees |
| Other checks | Launcher checks, `tools/verify-bar.sh`, `tests/verify.py` and the docs checks |
| Read-only run on this Mac | Six scopes under `~/projects`, each with findings. Halcyon's own repository reports only `legacy-deltas` and `no-context` |

**Deployment.** Commit `bb885ec`. `tools/apps.sh update bar` installed and verified bar release `fbfc4702287e`.

**Not yet built at stage 1:** the assigned identity in `scope list`, the `halcyon` command on `PATH`, and Contexts on this Mac. The full build below added the last two.

## Full build on this Mac · 2026-12-20

Built under the owner's answers for the full build. Everything runs on this Mac alone.

**Scopes and migration.**
- `halcyon scope migrate <path> --context <id>` moves a repository to `~/halcyon/scopes/<name>` with no link left behind. It also:
  - moves `docs/deltas/` to `deltas/` and renames improvised delta names to the timestamp pattern, using each file's first commit time. `--keep-names` keeps numbered names;
  - rewrites every markdown link to a moved file, adds the missing template files and an adoption delta, and commits only what it staged;
  - repairs worktrees, and carries Claude Code's per-folder history and Codex's project trust to the new path.
- `scope check` treats deltas and SPEC changes before the creation or adoption delta as history.
- `scope new --machine` creates the machine scope.

**Daemon.** `halcyond` serves the operation catalog on a 0600 Unix socket. It keeps one SQLite ledger per Context, in WAL mode, with an append-only journal.
- **Principals.**
  - A caller inside an attempt is that attempt's identity, found through the runner's process tree, whatever it claims.
  - A key file names an enrolled agent.
  - Anything else is the owner.
- **Commands** carry idempotency keys and expected revisions, and replies carry receipts in the P0-04 states.

**Headless jobs.**
- **Runners.** Each attempt has a detached runner with a launch nonce, a marker, a spool and an exit record. A restarted `halcyond` adopts live runners and places every crash window as the recovery table says.
- **Harnesses and environments.** The Claude stream-json and Codex app-server adapters run in worktree, checkout and host environments, with an allowlisted environment.
- **Policy.** Each scope's operating policy has a revision. Jobs may override any part, and Codex approvals become escalations.
- **Retries.** Work failures retry 3 times. Infrastructure failures retry 5 times, with backoff from 30 s to 30 min.
- **Responsibilities** fire by hand or by cron, with overlap, catch-up and jitter. Each fire is recorded before dispatch.

**Capacity.**
- **Signals:** Claude's `rate_limit_event` and statusline limits, and Codex's rate-limit reads and updates.
- **Admission:** the 70% and 80% reserve, with one live probe while a report is stale.
- **Switching** happens on a reported limit, as a linked attempt. It resumes the agent's session on the same account. On another account it starts fresh with a continuation note written from records.

**Sessions.**
- `halcyon open` starts a terminal on the `tmux -L halcyon` server. The server's config sets `update-environment` empty.
- Claude sessions get per-launch `--settings` hooks and a statusline that records limits and passes on the owner's own statusline.
- A session waiting for input while detached raises an escalation.
- Transcripts are archived at every end of turn and at the end.

**Evidence.**
- Every attempt keeps its launch record, spool, harness stream, the agent's own transcript with its hash, a patch and its records, beside the ledger.
- `halcyon evidence` renders a bundle that answers what, when, why, authority, revision, effects and recovery from records alone.
- `halcyon snapshot` and `halcyond restore` raise the generation. A snapshot from another machine restores as read-only history.

**Operators.** `halcyon delegation issue | revoke` comes from the owner only. An `agent:` holder receives a key file. An `identity:` holder covers that scope's attempts, each through an expiring grant that ends with the attempt. A responsibility acts on its creator's delegation, checked again at each fire.

**Mac surfaces.**
- Settings has an Operations page (Command-0) listing:
  - the daemon;
  - accounts and their limit states;
  - escalations, with answers;
  - sessions, delegations and recent jobs.
- The bar's activity feed announces jobs, escalations and limit changes. Activity records these as events only, with no content.

**Differences from the proposal.**

| Proposal | Built | Why |
| --- | --- | --- |
| A launchd transient unit per runner | A detached runner in its own session, under a LaunchAgent that abandons its process group. The PID and start time are journaled at spawn | No transient units on macOS. The crash windows map to: no PID, a PID without a marker, a marker |
| The protocol schema in `contracts/` | [operations-v1.schema.json](../docs/phases/Agents/operations-v1.schema.json) beside the proposal | `contracts/` and the glossary are pinned as P0.0 review inputs. Moving the schema there needs the owner to re-baseline that inventory |
| Separate `operations-protocol` and `integrations/agents` packages | The schema, plus the adapters in `packages/operations` and the runner in `apps/halcyond` | One machine and one language: no second implementation to check against yet |
| Estimates calibrated from history | A fixed estimate per attempt: 5% of a five-hour window, 1% of a weekly one | Marked as a shortcut in code until there is history to calibrate against |
| Aggregator, mirror and `ssh` connections on the Mac | `halcyond connect` bridges stdio to the socket. Nothing follows other machines yet | The other machines are offline. Linux builds wait, by the owner's decision |
| The launcher opens a session; the bar counts waiting sessions | Not built. `halcyon open <scope>` opens one, and escalations reach the bar's activity feed | A terminal launched with a command needs a change to the WM's launch path |
| Account sign-in through Ghostty on the target machine | `halcyon account login` replaces the current shell with one pointed at the account's home | One machine. The terminal the owner is in serves |

**Findings from building.**
- libdispatch blocks signals on its threads, and spawned processes inherit that mask. `halcyond` now starts every child with no blocked signals.
- Claude finds its sign-in only with `USER` and `TMPDIR` set. `halcyond` derives them when launchd leaves them out.
- Current Claude Code reports every limit window under `unifiedWindows`.
- tmux 3.7 prints a tab in a format as `_`.

**Verification.**

| Check | Covers |
| --- | --- |
| `halcyon-operations-check` | **Engine:** cron and zones, admission and the reserve, staleness, both retry budgets, switching, cancel, pause, stale edits, checkout locks and claims, surviving processes, delegations and revocation, fires and overlap, catch-up, approval expiry, generations and foreign ledgers.<br>**Daemon, against fixture agents in a temporary home and tmux socket:** the contract and hello, oversized and truncated frames, replayed keys and stale revisions, an account mismatch, attribution from inside an attempt, enrolled keys, two Contexts, adoption after the daemon is killed, a killed runner, both launch crash windows, sessions and escalations, snapshot and restore.<br>**Reconstruction:** a crash after a commit and a write outside, then a limit, then success on Codex with a continuation note, and a bundle that answers all seven questions |
| Other checks | `halcyon-scope-check` with migration fixtures, the input, activity, UI and launcher checks, `tools/verify-input.sh`, `tools/verify-bar.sh`, `tests/verify.py` and the docs checks |
| Live trials | In the disposable `ops-trial` scope:<br>- one Claude attempt, which reported a claude.ai sign-in, its windows and a patch;<br>- one Codex attempt, which reported a ChatGPT account, its weekly window and a patch;<br>- one shell session opened and closed;<br>- one evidence bundle |

A passing check is not acceptance. The reconstruction trial, in which the owner gives a fresh agent only a scope and a bundle, is still the owner's to run.

**This Mac.**
- **Context and accounts:** Context `personal`, with `claude-main` and `codex-main` adopted in place on the vendors' default homes.
- **Machine scope:** `~/halcyon/nkuhanas-macbook`.
- **Repositories:** six from `~/projects` were migrated into `~/halcyon/scopes/`. Uncommitted work stays uncommitted, untracked drafts stay in place, and each repository has one adoption commit on its current branch, unpushed.
- **Installed** by `tools/operations.sh install`:
  - `halcyon` and `halcyond` under `~/.local/lib/halcyon/<version>`, linked from `~/.local/bin`;
  - the `io.halcyon.halcyond` and `io.halcyon.tmux` LaunchAgents.

**Not built:** Linux builds, event triggers and cases, ACP adapters, desktop executors, the Mac's mirror of other machines, and the launcher and bar session surfaces above.

## Effect on earlier records

[SPEC §5](../SPEC.md#5-authority-concurrency-and-remote-work) requires remote operation over authenticated SSH and Tailscale, with no new public listener and with tmux preserving running work. The design keeps both rules: SSH stdio only, and a dedicated tmux server on each machine.

[remote.md](../docs/phases/G0.T/remote.md) proposed a route for remote agents to reach the Mac's desktop broker. D57 adds the opposite direction: the Mac directing work on other machines. The broker route stays separate and unbuilt.

The [profile contract](../profiles/README.md) keeps credentials, service paths and shell commands out of desktop profiles. Context settings are a separate file on each machine, with no secrets. Credentials stay in the vendors' own folders.

[D53](HAL-DELTA-0032.md) left remote sessions on the dotfiles runtime. The `rw` scripts stay there, unchanged, until a later cutover delta, and Halcyon never edits or removes them. A Halcyon build never installs, relinks, stops or restarts another tool implicitly. Installing on a machine, enabling linger and creating `/srv/halcyon` are explicit owner steps.

Halcyon's own repository is a scope. The full build moves it last, to `~/halcyon/scopes/halcyon`, with `docs/deltas/` becoming `deltas/` and the numbered names kept as history.

**SPEC §5 profiles.** SPEC §5 gives a principal "an expiring, task-scoped profile". Standing delegation to an agent operator keeps that rule. The delegation lasts, and each attempt receives its own expiring grant derived from it. The proposal maps SPEC §5's project, task, agent and host to scope, job, identity and machine. remote.md's publisher principal is the principal.

**SPEC §5 policy.** SPEC §5 asks for separate policy for credential use, privilege, destructive effects and external communication. The scope's operating policy is that explicit policy. Halcyon sets conservative defaults and no fixed rule.

**HAL-07.** SPEC moves to revision 0.2.1. HAL-07 changes from "Keep evidence local, bounded and redacted by default" to "Keep evidence on the owner's own machines and bounded". The recovery sentence is unchanged. This delta changes no existing component: those that already redact may keep doing so. Git and anything outside the owner's machines still carry no credentials or personal data, as [AGENTS.md](../AGENTS.md) requires.

**Agent authority.** The Agent authority row says agents draft deltas as proposals. The owner clarified that this applies while a delta is being drafted with the owner. The delta template gains `in progress` and `applied`.

## Open

- Installing on each further machine needs owner approval. Deploying Halcyon builds on this Mac is covered by the standing approval.
- Re-baselining the P0.0 inventory, so the protocol schema can live in `contracts/`.
- The owner's reconstruction trial.

Still open from before: whether the standing approval to deploy Halcyon builds covers an enrolled machine after its first install.
