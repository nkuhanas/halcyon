# HAL-DELTA-0036 · D57 · Agent operations

**Owner decisions · 2026-12-19 Pacific**

Starting point `65ce2b249992b82b347a4bca9d445d681f9554c7`.
- **2026-12-18:** the owner set the cutover order: file handlers ([D55](HAL-DELTA-0034.md)), the launcher ([D56](HAL-DELTA-0035.md)), then remote sessions and CLI agents.
- **2026-12-19:** the owner asked what already exists for one command center over Tailscale, spanning many machines and many inference accounts. The owner then widened the scope to persistent identities, durable jobs, scheduling, capacity and standing maintenance.

The agent surveyed existing systems in the [spike](../phases/Agents/spike.md) and asked questions in rounds. The [proposal](../phases/Agents/README.md) describes the resulting design.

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

The owner reviewed this delta, the proposal and the spike, and agreed with the direction. Before the operations data model is committed, the owner asked for further semantics to be reconciled. The table condenses the owner's words. The [revised proposal](../phases/Agents/README.md) answers them.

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

**Not yet built:**
- the assigned identity in `scope list`;
- the `halcyon` command on `PATH`;
- Contexts on this Mac. The owner names them.

## Effect on earlier records

[SPEC §5](../../SPEC.md#5-authority-concurrency-and-remote-work) requires remote operation over authenticated SSH and Tailscale, with no new public listener and with tmux preserving running work. The design keeps both rules: SSH stdio only, and a dedicated tmux server on each machine.

[remote.md](../phases/G0.T/remote.md) proposed a route for remote agents to reach the Mac's desktop broker. D57 adds the opposite direction: the Mac directing work on other machines. The broker route stays separate and unbuilt.

The [profile contract](../../profiles/README.md) keeps credentials, service paths and shell commands out of desktop profiles. Context settings are a separate file on each machine, with no secrets. Credentials stay in the vendors' own folders.

[D53](HAL-DELTA-0032.md) left remote sessions on the dotfiles runtime. The `rw` scripts stay there, unchanged, until a later cutover delta, and Halcyon never edits or removes them. A Halcyon build never installs, relinks, stops or restarts another tool implicitly. Installing on a machine, enabling linger and creating `/srv/halcyon` are explicit owner steps.

Halcyon's own repository is a scope. It keeps `docs/deltas/` and numbered names until the owner migrates it.

**SPEC §5 profiles.** SPEC §5 gives a principal "an expiring, task-scoped profile". Standing delegation to an agent operator keeps that rule. The delegation lasts, and each attempt receives its own expiring grant derived from it. The proposal maps SPEC §5's project, task, agent and host to scope, job, identity and machine. remote.md's publisher principal is the principal.

**SPEC §5 policy.** SPEC §5 asks for separate policy for credential use, privilege, destructive effects and external communication. The scope's operating policy is that explicit policy. Halcyon sets conservative defaults and no fixed rule.

**HAL-07.** SPEC moves to revision 0.2.1. HAL-07 changes from "Keep evidence local, bounded and redacted by default" to "Keep evidence on the owner's own machines and bounded". The recovery sentence is unchanged. This delta changes no existing component: those that already redact may keep doing so. Git and anything outside the owner's machines still carry no credentials or personal data, as [AGENTS.md](../../AGENTS.md) requires.

**Agent authority.** The Agent authority row says agents draft deltas as proposals. The owner clarified that this applies while a delta is being drafted with the owner. The delta template gains `in progress` and `applied`.

## Open

Building each stage after stage 1, installing on each machine and deploying all need owner approval.

Still open from before: whether the standing approval to deploy Halcyon builds covers an enrolled machine after its first install.
