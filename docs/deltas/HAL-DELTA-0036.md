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

## Effect on earlier records

[SPEC §5](../../SPEC.md#5-authority-concurrency-and-remote-work) requires remote operation over authenticated SSH and Tailscale, with no new public listener and with tmux preserving running work. The design keeps both rules: SSH stdio only, and a dedicated tmux server on each machine.

[remote.md](../phases/G0.T/remote.md) proposed a route for remote agents to reach the Mac's desktop broker. D57 adds the opposite direction: the Mac directing work on other machines. The broker route stays separate and unbuilt.

The [profile contract](../../profiles/README.md) keeps credentials, service paths and shell commands out of desktop profiles. Context settings are a separate file on each machine, with no secrets. Credentials stay in the vendors' own folders.

[D53](HAL-DELTA-0032.md) left remote sessions on the dotfiles runtime. The `rw` scripts stay there, unchanged, until a later cutover delta, and Halcyon never edits or removes them. A Halcyon build never installs, relinks, stops or restarts another tool implicitly. Installing on a machine, enabling linger and creating `/srv/halcyon` are explicit owner steps.

Halcyon's own repository is a scope. It keeps `docs/deltas/` and numbered names until the owner migrates it.

## Open

Building each stage, installing on each machine and deploying all need owner approval. These proposal recommendations are not decisions:
- agent adapters;
- reserve defaults;
- preemption and parallel attempts;
- the daemon language;
- where escalations wait.
