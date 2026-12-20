# Agent operations · spike

**Status · research only.** This answers the owner's 2026-12-19 request to survey existing systems before choosing a direction. Nothing here is accepted or built. [Prior art register](sources.md) lists each system read, with its commit, licence and citations. Proposals, owner decisions and checks are kept in separate sections below.

## Owner decisions so far

Recorded from conversation on 2026-12-19. A later delta should restate them against a reviewed revision.

1. One command center, on the Mac only. No phone client.
2. Hosts run detached daemons. Work continues without the Mac. Hosts run Arch, Debian (including 13 "trixie") and Ubuntu, plus a macOS build so the planned M5 Max (64 GB) can serve local inference.
3. Hard separation between profiles, for example a work profile that runs on API keys. Isolation is the lighter option: a separate config and credential directory per profile, under one Unix user.
4. Each profile pools its connected providers, and switching models is easy. Switching is automatic, with a Settings toggle. Finding F1 below asks to revisit the scope.
5. Provider-agnostic: Claude, Codex, Gemini and others. The dotfiles `rw` stack is a reference only.
6. Halcyon carries persistent agent identities, durable jobs, scheduling, capacity-aware orchestration and standing maintenance. It does this without becoming an intelligence layer or reimplementing agent harnesses. The headless lifecycle is independent of the desktop and the WM.
7. Derive primitives. Do not adopt whole systems or chase feature parity. Evaluate fit before committing.

## Short answer

**Derive, don't adopt.** No surveyed system fits whole:
- **The two products closest to a command center:**
  - Paseo kills every agent when its daemon restarts.
  - Happier cannot run without its relay server.
  - Neither has persistent identity or schedules against capacity.
- **Orchestrators:** Symphony, GitHub Agentic Workflows, Paperclip and Gas City each supply strong pieces. None schedules against quota windows, and none keeps credential boundaries intact during failover.
- **Durable-execution platforms:** Temporal, Hatchet, Inngest and Restate need a server, and River, DBOS and Oban need one database shared by every worker. Neither fits a Mac hub with hosts reached intermittently over SSH.

**Halcyon already has the core vocabulary.** The operations layer extends it to headless work rather than adding a second architecture:
- [SPEC §3](../../../SPEC.md#3-architecture) separates durable resources from instances, and receipts that end `uncertain` from admission and its recheck.
- [§5](../../../SPEC.md#5-authority-concurrency-and-remote-work), with HAL-11, and [remote.md](../G0.T/remote.md) already name project → task → attempt → agent, decision → attention, and the rule that tmux preserves running work.
- [P0-04](../../discovery/P0-04-control.md#4--actions-and-operation-receipts) defines operation states and grants.
- `packages/delegation` already models a principal, a task attempt, expiring leases, revocation and reconciliation, as fixtures.

**One finding needs an owner decision before any design** (F1 below): what vendor terms imply for automatic switching between subscription accounts.

## Findings that change the direction

**F1 · Subscription switching and vendor terms.** All quotes below were checked verbatim on 2026-12-19. This is not legal advice.

| Source | Text |
| --- | --- |
| [Claude Code legal](https://code.claude.com/docs/en/legal-and-compliance) | "Advertised usage limits for Pro, Max, and Ultra plans assume ordinary, individual usage of Claude Code and the Agent SDK." |
| | "developers may not collect, store, or intermediate Claude.ai credentials or session tokens." |
| | An end user may sign in to the **unmodified** Claude Code binary with their own subscription. |
| [OpenAI terms](https://openai.com/policies/terms-of-use/) (1 Jan 2026) | Forbids anyone to "circumvent any rate limits or restrictions". |
| Both vendors | Forbid sharing account credentials. Neither forbids one person holding several accounts. |

Consequences:
- **Halcyon must never read, store, refresh or proxy a subscription OAuth token.** That rules out several patterns found in the survey:
  - Happier's central token refresher and its rewriting of credential files;
  - Gas Town swapping Keychain entries;
  - any OAuth-holding gateway, such as Bifrost's subscription mode, CLIProxyAPI or claude-relay-service;
  - polling `api.anthropic.com/api/oauth/usage` with the account's token.
- **Each account signs in through the vendor's own flow,** inside its own config home. Capacity is observed only through what the agent itself reports.
- **Rotating between same-vendor subscriptions to keep working past a plan's limits** sits close to "circumvent any rate limits" and to the "ordinary, individual usage" assumption.

**Proposal:** automatic switching covers:
- waiting for a window to reset;
- moving to another provider or to an API-key account the owner configured in the same profile;
- moving to local models.

Rotating between subscriptions of the same vendor becomes a separate setting, off by default, that shows these terms.

**F2 · "Profile" is already taken.** In Halcyon, a profile is the desktop profile (`profiles/local/profile.json`). Its [contract](../../../profiles/README.md) forbids credentials, service paths and shell commands. The hard boundary the owner described needs its own name and store. This spike calls it a **realm** as a placeholder; the name is the owner's choice.
- A realm's non-secret definition (hosts, account IDs, budgets, reserves) can live under `profiles/local/`.
- Its credentials never leave the per-realm config homes on each host.

**F3 · Realms need physically separate stores.** Paperclip separates tenants by `companyId` and Gas City by a bead-ID prefix, both inside one shared store. That is not enough for this requirement. Proposal:
- one ledger file and one coordinator process per realm;
- separate config homes on every host;
- no reference, borrowing or failover across realms;
- the Mac UI merges read-only views across realms.

Kueue models the same rule: a queue with no cohort cannot borrow at all.

**F4 · Agents must live outside the daemon's process tree.** Paseo loses agents on every restart, and its resume after a restart is off by default and best-effort. Happier spawns a detached runner per session in its own systemd scope, with a marker file holding a process fingerprint. A new daemon adopts the live runners. On Linux, a tmux server started from a service also dies when that service restarts, because it shares the service's cgroup.

**F5 · The Mac sleeps.** If the Mac is the only scheduler, closing the lid stops new dispatch, retries and schedules. Admitted work keeps running on hosts. That is fine for development and wrong for incident response at 03:00. See open decision 2.

## How the concerns fit Halcyon

| Concern | Already in Halcyon | New |
| --- | --- | --- |
| Identity | A principal with an expiring, task-scoped grant (SPEC §5, P0-04 §6) | A durable identity holding responsibilities, grant names, allowed hosts and memory references. It never holds a credential, model or harness session |
| Durable work | Project → task → attempt → agent, with an attempt generation (remote.md). Receipts with `uncertain` | A per-realm ledger that survives Mac and daemon restarts. A session is only an attempt |
| Scheduling | None | Schedules, triggers, dependencies and gates |
| Capacity | HAL-10 allocates compute separately. HAL-14 budgets cost | Windowed capacity that is observed, not metered, with an interactive reserve |
| Authority | Credential use, destructive effects and external communication need separate policy (SPEC §5) | An authority ladder and mediated effects |
| Attention | Decision → attention, with badges and no auto-focus (remote.md). Activity notifications | Escalation cases and an approval inbox |
| Evidence | The bounded activity journal, HAL-07 | Attempt journals on hosts under the same privacy rules: no transcripts in Git or default traces |
| Desktop independence | tmux preserves execution. Execution is separate from presentation (remote.md) | The coordinator runs as its own headless process, never inside the bar, WM or Input. Desktop apps are clients |

## Proposed primitives

Each primitive is followed by its invariant and the systems it was derived from.

1. **Realm.** Every object belongs to exactly one realm. Each realm has a separate ledger, config homes and coordinator. Nothing fails over or borrows across realms. Checks use an independent second realm. *From: Kueue cohorts; Paperclip and Gas City as the negative examples.*
2. **Identity.** Name, realm, responsibilities, grant names, allowed hosts, and memory as explicit, schema-bounded handoff notes in the ledger. A change of harness or model creates new attempts under the same identity. A restored harness transcript is data, never identity or instruction. *From: Gas Town's identity, sandbox and session layers; Gas City's agents as pure configuration; gh-aw's "restored history is untrusted".*
3. **Job.** An immutable revision of intent: spec, requirements, class (interactive or background), priority, idempotency key, retry policy, deadlines, concurrency keys, dependencies, identity. An edit creates a new revision. A terminal state is written, never inferred from an exit code. *From: gh-aw's work queue, Temporal, River.*
4. **Attempt.** One execution on one host, under one account, harness and harness session, with an epoch. Append-only.
   - Moving to another host or account after side effects may have happened makes a new attempt.
   - A retry appends an attempt. Preemption, an exhausted quota, a lost host or a start timeout requeue the job without spending a retry.
   - A report carrying a superseded epoch is kept as evidence and never moves the job.

   *From: Symphony, River's snooze, Kueue.*
5. **Claim and lease.** The claim is durable: a compare-and-swap write in the ledger. The lease is ephemeral and lives on the host.
   - One heartbeat per host carries the status of every attempt on it. The reply carries cancel and yield requests.
   - An unknown probe result never means dead.
   - Only the side that granted a lease may expire it, and only after a grace period longer than the sync interval.
   - No lease expires while the coordinator is asleep. It reconciles every host before declaring anything lost.

   *From: Beads, Paperclip, Temporal, Gas City.*
6. **Ready and gates.** Readiness is a pure function of the ledger. Dependencies (`afterok`, `afterany`, `afternotok`), timers, CI or PR checks and human approvals are all gate nodes, not special cases. A dependency that can never be satisfied cancels its child, with that reason. *From: Beads, Slurm.*
7. **Trigger and schedule.** Each fire is persisted with an idempotency key (`schedule@nominal-time` or `trigger@event-key`) before dispatch.
   - Each schedule states its own overlap policy (skip, buffer one, cancel the other, or allow all), catch-up window, jitter and pause on failure.
   - A gate on when work *may* run is separate from what wakes it.

   *From: Temporal Schedules, Gas City orders, Renovate, systemd timers.*
8. **Capacity, reservation and admission.**
   - **Kinds of account:** a subscription with observed windows, an API key with a budget and rate limits, and local compute slots.
   - **Admission:** a background job is admitted only if, for every window, used + estimate ≤ cap − reserve.
   - **When admission fails:**
     - a full window retries at `resets_at`;
     - stale data admits only a bounded probe;
     - an unknown cost blocks.
   - **Matching:** two-sided, against host and account, with a typed requirements struct rather than an expression language.
   - **Holds versus locks:** capacity holds are separate from exclusive locks. A job waiting on the owner releases its capacity but keeps its worktree.
   - **Limit state per account window:** Available → Warning → Throttled, Exhausted until the reset, SpendCapped, AuthFailed or Unknown.

   *From: Kueue admission checks and lending limits, HTCondor matchmaking, Paperclip's reserve per run, Inngest and Trigger.dev concurrency.*
9. **Responsibility.** A versioned producer of jobs, declared in the project repo with no secrets.
   - **Declared fields:** trigger, gate, scope, grant names, highest rung, budget, dedup key, group-by, cooldown and escalation.
   - **Binding:** it is bound to a realm and an identity locally.
   - **Firing:** a fire becomes a Signal, then a Case, then a Job.
     - A case is the dedup unit, unique while open. It freezes its escalation policy when created.
     - Overflow beyond a group cap becomes one storm case that notifies the owner and spawns no agents.
     - A parent case, such as a host or the tailnet being down, mutes its children.

   *From: Grafana OnCall, Alertmanager, PagerDuty dedup keys, Renovate, gh-aw.*
10. **Authority ladder and mediated effects.**
    - **Rungs:** R0 observe, R1 report, R2 act in a sandbox, R3 propose (branch or PR), R4 act with approval, R5 act within a pre-approved allowlist.
    - **Starting point and climbing:** every run starts at R0 and climbs only by emitting a typed, bounded request.
    - **Where credentials live:** the agent never holds publish credentials. A trusted executor applies requests with the realm's credential.
    - **Explicit outcomes:** "no action" and "incomplete" are explicit, and silence is failure.
    - **Production and unattended runs:** production changes are always R4. An unattended request for approval fails closed.
    - **What an approval is:** a decision about one exact action, recorded like a receipt.

    *From: gh-aw safe outputs; HolmesGPT's read-only toolsets, separate remediation server and fail-closed approval; Symphony stripping secret variables.*
11. **Escalation.** Raised when a run needs input or permission, exhausts its retries (the dead letter), hits a fatal error, starves past its deadline, or needs its result reviewed.
    - The job waits on the owner.
    - Delivery follows remote.md: badge and inbox, never auto-focus.
    - Acceptance is never inferred from an exit code or a passing verifier.
12. **Checkpoint.** Kinds: harness session, which stays on its host; git ref, which can live off the host; and handoff note. Only an off-host checkpoint allows failover to another host. An interrupted command is never re-run blindly; the next attempt is told instead. *From: Hatchet's durable agent recipe, Temporal's heartbeat details.*

**Job states.**
- The main path is blocked → queued → running → succeeded | failed | cancelled, with side states waiting on owner, paused and cancelling.
- One transaction admits a job: it creates the attempt, takes the capacity hold and locks, and queues the outbox command.
- Paused stops admission only.
- A deadline counts across all attempts.

**Attempt states.**
- The main path is admitted → starting → running. An attempt then ends as one of: succeeded, failed (retryable or fatal), needs input, preempted (quota, reserve or owner), cancelled, lost, or start timeout.
- It enters running only after the host has journaled the PID, process start time and harness session ID.
- A lost attempt is fenced. If its host returns with the process still alive, the host is told to stop it.

## Execution layer

**Host daemon**, a proposal:
- **Processes:**
  - A detached runner per attempt, in its own systemd scope or LaunchAgent session, with a marker file holding the PID, process start time and a respawn descriptor without secrets.
  - A restartable `halcyond` that owns no agent processes.
  - An optional dedicated tmux server (`tmux -L halcyon -D`), never restarted by upgrades, where an owner wants to attach.
- **Agents:**
  - ACP v1 over stdio as the common shape and the generic adapter. Gemini, OpenCode and goose speak it natively.
  - For Claude, the unmodified CLI in headless stream-json mode, the cleanest fit for F1. For Codex, its app-server over stdio.
  - Paseo and Happier both made the same split. It avoids requiring Node on every host for the ACP adapters.
  - **Switching models:**
    - first, the ACP config option whose category is `model`;
    - otherwise, the agent's own method;
    - as a last resort, restart the agent and resume the session.
- **What the daemon adds** beyond any agent protocol:
  - its own session index;
  - pending approvals, stored and re-sent on reconnect;
  - a needs-attention state;
  - continuation of turns interrupted by a restart.
- **Transport:**
  - `ssh host halcyond connect`, a stdio bridge to a 0600 Unix socket, with no network listener.
  - The owner's ControlMaster is reused through `ssh -G`.
  - A magic line, then a hello carrying protocol min and max, features, host ID and epoch.
  - NDJSON, pings every 5 s with 15 s meaning dead, and idempotency keys on every mutation.
  - Catch-up from a journal by epoch and sequence; a gap or reset sends a snapshot.

  This follows remote.md's framing and continuity rules.
- **Install and upgrade:**
  - An immutable directory per version plus a `current` symlink.
  - The signature is verified on the Mac before upload.
  - Connect first; install only when the handshake fails.
  - Static musl binaries, to avoid glibc floors.
  - Enabling linger needs the owner's sudo and stays an explicit step.
- **Language:** Swift through the static Linux SDK, if a one-day check passes:
  - x86_64 and aarch64 musl builds with FoundationEssentials, SQLite and `posix_spawn`;
  - an acceptable binary size;
  - runs on Debian 12 and Arch.

  Otherwise, Go. A Codable protocol package shared with the Mac removes the version skew that troubles Paseo.
- **State detection,** in order:
  1. process liveness;
  2. agent protocol state;
  3. hooks configured per launch, never in global agent config;
  4. pane title or program status;
  5. silence.

  Screen scraping stays off by default.
- **Worktrees:** a branch `halcyon/<id>` with its base commit recorded. Never remove the main worktree, and never `--force` without confirmation.

**Accounts and providers.**

| Agent | Isolated home | Caveat |
| --- | --- | --- |
| Claude Code | `CLAUDE_CONFIG_DIR` | Transcripts live inside it, so changing account means a new attempt with a handoff note. On macOS the Keychain item is keyed per directory |
| Codex | `CODEX_HOME` | The keyring entry is keyed per home. The app-server ignores `CODEX_API_KEY` |
| Gemini CLI | `GEMINI_CLI_HOME` with `GEMINI_FORCE_FILE_STORAGE=true` | Without the second variable, every profile shares one fixed macOS Keychain item |
| OpenCode | `OPENCODE_CONFIG_DIR` with `OPENCODE_DB`, or `XDG_*` | Credentials live in its SQLite database |

**Capacity signals,** from agents only:

| Source | Signals |
| --- | --- |
| Claude | The SDK `rate_limit_event`, plus the five-hour and seven-day `rate_limits` in statusline data, and the `StopFailure` hook |
| Codex | `account/rateLimits/read`, through its own app-server, without spending a turn |
| Gemini | Its private quota call |
| API keys | Rate-limit response headers |
| Local servers | Their metrics endpoints |

These usage figures are provider percentages that go stale between runs. Estimates of a job's cost must be calibrated against real attempts before any reserve is trusted.

**Gateways.** None at first. Rate limits apply per organisation, so several keys from one org add nothing. Add Bifrost (Apache-2.0, one Go binary) per realm per host, on loopback only, when API keys span several orgs or clouds. Two notes on LiteLLM:
- It cools a deployment down for a fixed time rather than until the provider's reset.
- Two of its PyPI releases were malicious in March 2026.

**Local inference.**
- **Servers:**
  - `llama-server` in router mode, with `--api-key` and `--metrics`, bound to loopback behind `tailscale serve`.
  - Ollama as a convenience.
  - vLLM or SGLang on Linux GPU hosts.
- **What each agent accepts:**
  - Codex accepts only the Responses API.
  - Gemini has no OpenAI-compatible path.
  - Claude needs an Anthropic-format endpoint, which llama-server, vLLM and Ollama provide.
- **Catalogue:** a models.dev snapshot plus each server's live `/v1/models`.
- **What 64 GB runs:** suitable for bounded edits, subagents and private work. Not a replacement for frontier models on long runs.

## Adopt, derive, own

| Disposition | What |
| --- | --- |
| Use unmodified, as external tools | OpenSSH, Tailscale, tmux, the vendor CLIs, llama.cpp, models.dev data |
| Reuse code, keeping the notice | Happier (MIT): the per-vendor tables classifying limit and sign-in errors, recipes for an isolated home per agent, and service unit templates. Paseo (Apache-2.0): the protocol compatibility rules and the SSH arguments. mutagen (MIT): install and handshake. The ACP schema (Apache-2.0) |
| Patterns only | Symphony, gh-aw, Beads, Gas City, Paperclip, Temporal, River, Kueue, HTCondor, Slurm, HolmesGPT, Alertmanager, Grafana OnCall, Renovate, Wolfpack, agent-deck, distant. Also, because of copyleft or proprietary licences: Zed (GPL), Claude Squad (AGPL), new-api (AGPL), Claude Code |
| Halcyon owns | Realm, identity and job ledger. Admission scheduler. Responsibility and case store. Mediated-effect executor. Host daemon. Mac surfaces |
| Reject | Temporal's server and its replay of workflow code. Gateways or relays that hold OAuth tokens. Org charts and role personas. LLM supervisors, watchdogs or threat gates. Dedup in prompts. Screen scraping as a control channel. Multi-master ledger merging |

## Pitfalls collected

| Risk | Seen in | Guard |
| --- | --- | --- |
| A daemon restart kills its agents | Paseo | Runners outside the daemon's process tree |
| A service restart or logout kills tmux | systemd cgroups, `KillUserProcesses` | A separate scope or unit. Linger as an explicit owner step |
| A reused PID is mistaken for a live agent | general | Fingerprint by PID plus process start time |
| Divergent liveness stores | Gas Town's three heartbeat stores | One liveness source per attempt |
| A quiet but working process is ended and counted as success | gh-aw's watchdog | Success needs an explicit output |
| Pending work silently dropped, or docs that disagree with code | gh-aw's `queue: single` and its concurrency groups | Checks against the actual behaviour |
| The main repo deleted during worktree cleanup | agent-deck #1200 | Refuse the main worktree, no forced fallback |
| Writing another tool's global config | agent-deck's hook injection | Settings per launch only |
| Shell rc noise corrupting the protocol | general | A magic line before the hello |
| Unix socket path length on macOS | agent-deck #2837 | Short state paths |
| Credentials spread across hosts | Happier copying an account-wide key, Paperclip shipping identity keys | Credentials stay in each host's realm home |
| A listener on every interface by default | Happier's peer transfer | Loopback or SSH stdio only |
| Retries draining quota | Sidekiq's 25 retries over about 20 days | About 3 retries, then escalate |
| An interrupted side effect re-run | general | Tell the next attempt instead |
| Undocumented usage endpoints and headers | Claude's unified headers, `oauth/usage` | Treat as hints. Prefer documented SDK events |

## Dotfiles precedent

The `rw` stack in `arch-hyprland-dotfiles/macos/scripts` is Codex-centred. Keep its transport and operations patterns:
- `enclave_ssh.py`: SSH masters pinned to a Secure Enclave identity;
- `remote-codex-proxy.py`: a byte-preserving bridge over plain SSH exec;
- `tailnet-ssh-recover.py`: bounded reconnects;
- `remote-clipboard.py`: explicit clipboard relay over OSC 52;
- `deploy-remotes.sh`: forward deployment of tmux, Mosh, Atuin and terminfo.

Leave out the Codex app-server protocol and the proxy that rewrites image paths.

## First slice, if approved

The slice would test the riskiest assumptions first. Each step would use offline fixtures with two independent realms and no live desktop.

1. The one-day static Linux check for the Swift daemon.
2. One realm and one host: a detached runner that survives a daemon restart, with journal catch-up over SSH stdio. Read-only from the Mac.
3. A ledger with jobs, attempts, claims, leases and one schedule. Restart, sleep and host-loss trials.
4. Capacity observation only, with no switching. Run the limit state machine on real signals and calibrate cost estimates.
5. One R0/R1 responsibility, for example a CI failure report, on a disposable repo.

## Open decisions

1. The name for the hard boundary: realm, agent profile, or something else (F2).
2. Where each realm's ledger lives: on the Mac (simplest), or on an always-on host so maintenance keeps running with the lid closed (F5). Also whether hosts may run delegated schedules while the Mac sleeps.
3. The scope of automatic switching, given F1.
4. Agent adapters: native Claude CLI plus Codex app-server plus generic ACP, with no Node on hosts. Or ACP adapters everywhere, which needs Node.
5. Interactive reserve defaults: a percentage per window, and time-of-day windows.
6. Whether soft preemption is on, and the policy for parallel attempts.
7. The daemon language, after the Swift check.
8. Where escalations go while the Mac is closed. The tailnet's own alerting path stays authoritative for paging.
