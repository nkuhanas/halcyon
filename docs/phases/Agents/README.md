# Agent operations · proposal

**Status · proposal for owner review.** [D57](../../deltas/HAL-DELTA-0036.md) records the owner's decisions. The [spike](spike.md) and the [prior art register](sources.md) hold the research behind them. Nothing is built, installed or deployed. Each stage, each install on a machine and each deployment needs separate owner approval.

Halcyon runs coding agents as durable work on the owner's machines:
- **Machines own their work.** Every machine runs a Halcyon daemon that owns the work on it. The Mac shows every machine's work and sends commands.
- **Scope and Context.** Work always happens inside a scope, one of the owner's provenance repositories. It runs under that scope's Context, which fixes the accounts it may use.
- **What Halcyon does.** It launches unmodified vendor agents, schedules them, watches their capacity, escalates to the owner and keeps the record. It never decides what an agent should think or do.

This is the first Halcyon component that runs away from the Mac. It replaces the dotfiles `rw` stack for remote terminal sessions.

## Terms

| Term | Meaning | Rule |
| --- | --- | --- |
| Machine | A Mac or Linux host running `halcyond` | Reached from the Mac over SSH on the tailnet |
| Context | The hard boundary for accounts and work, such as personal or work | Nothing references, borrows or fails over across Contexts |
| Scope | A git repository with `SPEC.md`, `AGENTS.md`, `CONTRIBUTING.md` and `deltas/` | Names exactly one Context. Scopes do not nest |
| Identity | The agent assigned to a scope | Holds no credential, model or session. Records its work only in its scope |
| Account | One vendor sign-in or API key in a Context, with its own config folder on each machine | The owner signs in through the vendor's flow. Halcyon never holds the credential |
| Job | A durable request for work in one scope on one machine | Lives and dies with its machine. Its outcome is written down, never inferred |
| Attempt | One run of a job, under one account and one agent session | Append-only. A retry adds an attempt |
| Session | A job whose agent runs in a terminal the owner attaches to | Attaching or detaching never affects the job |
| Responsibility | A standing producer of jobs for a scope, with a trigger and limits | Never acts above its declared rung |
| Escalation | A job waiting on the owner | Never takes focus. Acceptance is never inferred |

## Scopes

**Create.** `halcyon scope new <slug> --context <id> [--remote <url>]` makes `<root>/scopes/<slug>`:
1. Runs `git init`.
2. Adds the four files from the templates, plus a first delta recording the creation.
3. Commits them together.
4. With `--remote`, sets the remote. It never creates a remote repository and never pushes.

The root is `/srv/halcyon` on Linux and `~/halcyon` on macOS, a per-machine setting. On Linux, the owner creates `/srv/halcyon` and hands it over once, at setup. If the root is missing, the command explains that step; it never runs `sudo`.

**Templates.** They are short and the owner can edit them. Halcyon never overwrites a scope's copies.
- `SPEC.md`: a title, a status line with the revision, and sections for purpose, current behaviour and constraints.
- `AGENTS.md` tells agents to:
  - read SPEC, CONTRIBUTING and the recent deltas first;
  - record their work in this scope as deltas;
  - never touch another scope unless the owner explicitly asks;
  - commit on a branch;
  - write owner decisions only from the owner's own words;
  - keep proposals, evidence and decisions apart.
- `CONTRIBUTING.md`: how changes are checked, the commit convention, and the scope's push and merge policy (`none` by default).
- `deltas/TEMPLATE.md`, shown below.

**Delta template.** The file is `deltas/YYYY-MM-DDTHH-MM-SSZ-slug.md`: the UTC time of writing, then lowercase words joined by hyphens.

```markdown
# Title

- **Status:** proposed | accepted | rejected | superseded by `deltas/<file>`
- **Owner decision:** the owner's words and the date, or "pending"
- **Base revision:** the commit the change starts from
- **What:** the SPEC sections or behaviour that change, before and after
- **Why:** the request or reason
- **Effects:** consumers, compatibility and migration
- **Evidence:** checks run and their results, kept apart from the decision
- **Rollback:** how to undo it
```

**Discover.** `halcyon scope list` reports every scope under the root and any extra roots. For each it shows the Context, assigned identity, branch, remote and latest delta. On this Mac, `~/projects` is an extra root until the owner moves each scope; Halcyon never moves a repository. The Mac's combined view merges every machine.

**Check.** `halcyon scope check [path]` reports problems and never rewrites anything. It flags:
- a missing file;
- a SPEC change with no delta in the same commits;
- a delta whose name or fields don't match the template;
- a nested scope;
- a missing remote;
- deltas kept in `docs/deltas/`;
- a scope without a Context.

Existing scopes keep their layout until the owner migrates them. That includes Halcyon's own repository.

**Registry.** A scope's Context and identity are machine-local settings, not files in the repository. A shared work repository therefore carries nothing Halcyon-specific beyond the four files and its deltas.

## Contexts and accounts

Each machine keeps one settings file per Context, holding no secrets:
- **Linux:** `~/.config/halcyon/contexts/<id>.json`
- **macOS:** `~/Library/Application Support/Halcyon/Agents/contexts/<id>.json`

Each file lists:
- **Accounts:** ID, vendor, and kind (subscription, API key or local). It also says whether this machine may run the account's background work: one machine by default, and the Mac warns when two machines claim the same account.
- **Scopes:** path, identity and responsibilities.
- **Capacity:** the reserve per window, and whether switching is on.

**Account homes.** `halcyond` creates a folder for each account under its state directory, and launches the agent with the vendor's variable pointing at it:

| Agent | Variables | Note |
| --- | --- | --- |
| Claude Code | `CLAUDE_CONFIG_DIR` | macOS Keychain items are keyed per folder |
| Codex | `CODEX_HOME` | The keyring entry is keyed per home |
| Gemini CLI | `GEMINI_CLI_HOME` and `GEMINI_FORCE_FILE_STORAGE=true` | Without the second, all accounts share one Keychain item |
| OpenCode | `OPENCODE_CONFIG_DIR` and `OPENCODE_DB` | Credentials live in its database |

Within one Context, accounts of the same vendor may share the vendor's transcript folder, so a session can resume after a switch. Nothing is shared across Contexts.

**Sign-in.** `halcyon account login <context> <account> [--machine <m>]` opens Ghostty on the Mac, connected to that machine, with a shell already set to the account's home.
- The owner runs the vendor's own login there. API-key accounts too: Claude's `apiKeyHelper` or console login, `codex login --with-api-key`, Gemini's settings.
- Halcyon then reads only whether the account is signed in, through the vendor's status command where one exists.
- It never reads, stores, refreshes or proxies the credential.

**Switching.**
- It happens only on a limit or sign-in signal the provider reported, inside the job's Context.
- At most one switch per turn and three per session-hour, each recorded on the attempt.
- A window the provider reports as full is never retried before its reset time.
- For headless jobs, switching is automatic while the Context's toggle is on.
- For sessions, a new session starts on an available account automatically. A running session switches only when the owner confirms, because restarting an agent under the owner's hands is disruptive.

## Work

**Sessions** replace `rwork`. `halcyon open <machine> <scope> [--agent claude|codex|gemini|opencode|shell]`:
- **Where the agent runs:** the machine's `halcyond` creates or reuses a tmux window in its own server, `tmux -L halcyon`, at the scope root, with the account home set.
- **Attaching:** the Mac opens Ghostty attached through `ssh -t`. A session on the Mac itself needs no SSH. Detaching leaves the agent running, and `halcyon sessions` lists sessions to reattach.
- **State:** comes from pane liveness and from hooks set for each launch (for Claude, `--settings` with hooks that call `halcyond hook`). Halcyon never edits the owner's global agent settings. A session that waits for input while detached raises an escalation.
- **Usage:** Claude's `rate_limits` reach Halcyon through a statusline command set for each launch. It passes the line on to the owner's own statusline.
- **Clipboard:** OSC 52 through tmux and Ghostty. Relaying pasted images is out of scope for now.

**Headless jobs.** `halcyon run <machine> <scope> --prompt …`, a schedule or a responsibility creates a job.
- The machine's scheduler admits it. A runner then starts the agent in a git worktree on branch `halcyon/<job>`, kept under Halcyon's state directory rather than in the scope folder.
- A job never moves to another machine. While its machine is unreachable, the Mac shows the job as unreachable.

**Adapters** (open decision 1):
- **Claude:** the unmodified CLI in headless mode, `--output-format stream-json --input-format stream-json`.
- **Codex:** `codex app-server` over stdio.
- **Gemini, OpenCode, goose and others:** ACP v1 over stdio.
- **Common shape:** every adapter maps to one internal interface: start or resume a session, prompt, cancel, permission request, update, end of turn, limit signal.
- **No Node needed** on machines.

**Job states.**
- The main path is blocked → queued → running → succeeded, failed or cancelled. Side states are waiting on owner, paused and cancelling.
- One transaction admits a job: it creates the attempt, takes the capacity hold and the worktree lock, and queues the runner command.
- Paused stops admission only. A deadline counts across all attempts.

**Attempt states.**
- The main path is admitted → starting → running. An attempt ends as one of: succeeded, failed (retryable or fatal), needs input, preempted, cancelled, lost, or start timeout.
- It counts as running only once the machine has journaled the runner's PID, process start time and agent session ID.
- An exhausted quota, preemption, loss or a start timeout requeues the job without spending a retry.
- Retries default to 3, with backoff and jitter, then escalate.
- An interrupted command is never re-run blindly. The next attempt is told what was interrupted.

**Schedules.** Cron with a time zone, plus:
- an overlap policy: skip (the default), buffer one, cancel the other, or allow all;
- a catch-up window;
- jitter;
- pause.

Each fire is recorded as `schedule@nominal-time` before dispatch, so a restart cannot fire it twice.

**Responsibilities.** A responsibility names its scope, trigger, prompt, highest rung, budget and escalation.
- Stage 4 supports manual and scheduled triggers.
- Stage 6 adds event triggers, such as CI failures and Alertmanager. Each event goes through a case:
  - a dedup key that is unique while the case is open;
  - grouping;
  - a cap that turns overflow into a single case that starts no agents;
  - a cooldown.

## Capacity

- **Signals** come only from what agents and servers report:
  - Claude: `rate_limit_event`, statusline `rate_limits` and the `StopFailure` hook;
  - Codex: `account/rateLimits`, through its own app-server;
  - Gemini: its quota errors;
  - API keys: rate-limit headers;
  - local servers: their metrics.
- **Limit state per account window:** available, warning, throttled until `retry-after`, exhausted until the reset, spend-capped, sign-in failed, or unknown.
- **Admission:** background work is admitted only if, for every window, used plus the estimate stays at or under the cap minus the reserve. The recommended reserve (open decision 2):
  - background work stops at 70% of a five-hour window and 80% of a weekly window;
  - it parks when the provider warns;
  - there are no time-of-day windows by default.
- **Estimates:** they start from history per scope and kind of job, and are calibrated against real attempts. A kind of job with no history runs only while a fresh observation is under the threshold.
- **Preemption and parallel attempts:** soft preemption is off, and each job has one live attempt (open decision 3).
- **Local models:** capacity counts as slots per machine, not windows.

## Authority

**Rungs.**

| Rung | Allows |
| --- | --- |
| R0 | Observe |
| R1 | Report |
| R2 | Act in a sandbox |
| R3 | Propose: commit on a branch and draft deltas |
| R4 | Act with approval |
| R5 | Act within a pre-approved allowlist |

- Headless jobs default to R3.
- A scope's `CONTRIBUTING.md` decides whether pushing or merging is ever allowed.
- Production changes are always R4.

**Approvals.**
- A headless agent's permission request goes to the owner's inbox.
- A Context may auto-answer requests that fall within the job's rung.
- An unattended request waits as an escalation, and is denied if it expires.

**Limits of enforcement.** Every Context runs under one Unix user. Within that, Halcyon can:
- withhold the owner's git and cloud credentials from an agent's environment (no `SSH_AUTH_SOCK`, no tokens);
- set the agent's own permission rules for each launch;
- check remote refs afterwards.

It cannot stop a determined process from reading files the user can read. [remote.md](../G0.T/remote.md) already calls policy advisory for a shell running as the same user. A separate Unix user per Context remains the stronger option if this proves insufficient.

## Escalations and attention

An escalation is raised when a job:
- needs input or permission;
- exhausts its retries;
- hits a fatal error;
- starves past its deadline;
- has a result to review.

The owner sees it in the Mac's inbox and as a count in the bar, with a notification when policy calls for one. Nothing takes focus. While the Mac is closed, escalations wait on their machine and arrive when the Mac reconnects (open decision 5). Acceptance is never inferred from an exit code or a passing check.

## Architecture

**Processes on every machine.**
- `halcyond` holds the ledgers, scheduler, admission and triggers, and is the SSH endpoint. It can restart freely, because it owns no agent processes.
- One runner per headless attempt runs in its own systemd scope or launchd job. A marker file holds its PID, process start time and a respawn descriptor without secrets. A restarted `halcyond` adopts the live runners.
- `tmux -L halcyon -D` hosts sessions under its own unit, and upgrades never restart it.

**On the Mac**, `halcyond` also aggregates:
- It keeps one SSH connection per enrolled machine and follows each machine's journal.
- It serves the CLI and UI over a Unix socket with mode 0600.
- Desktop apps are its clients. The bar, WM and Input do not depend on it.

**Ledgers.**
- One SQLite file per Context per machine, in WAL mode, written only by that machine's `halcyond`.
- Contents: jobs, revisions, attempts, schedules and their fires, responsibilities, cases, escalations, capacity observations, and an append-only journal.
- Agent transcripts stay in the vendors' own folders. Ledgers keep pointers to them.

**Protocol.** `ssh <machine> halcyond connect` bridges stdio to the daemon's socket. There is no network listener.
- **Opening:** a magic line, then a hello with the protocol minimum and maximum, features, machine ID and journal epoch.
- **Transport:** newline-delimited JSON-RPC, a ping every 5 s, and the link counted dead after 15 s. The owner's SSH ControlMaster is reused through `ssh -G`.
- **Catch-up:** the Mac subscribes from a journal position (epoch and sequence). A new epoch, or a gap beyond retention, gets a snapshot instead.
- **Commands:** submit, edit, pause, cancel, approve, open and scope create. Each carries an idempotency key and the revision it expects. The machine replies with a receipt in the [P0-04](../../discovery/P0-04-control.md#4--actions-and-operation-receipts) states: admitted, verified, denied, stale, superseded, failed or uncertain.
- **Local use:** the Mac's local socket speaks the same protocol.

**Packages.**
- `packages/operations`: the model, state machines, admission and scope check. Pure, and testable offline.
- `packages/operations-protocol`: Codable messages shared by the Mac and Linux builds.
- `integrations/agents`: the adapters and account homes.
- `apps/halcyond`: the daemon executable for Linux and macOS. The existing dependency check guards that its graph excludes AppKit.
- `templates/scope`: the scope templates, built into the CLI and daemon.
- Reuse `packages/workflows` for tmux pane identity and Ghostty launches.

**Language** (open decision 4). Swift through the static Linux SDK, if a one-day check passes:
- x86_64 and aarch64 musl builds with FoundationEssentials, SQLite and `posix_spawn`;
- an acceptable binary size;
- runs on Debian 12 and Arch.

Otherwise Go. That loses the shared protocol package, so the Mac would need types generated from a schema.

**Install.** From the Mac, `tools/hosts.sh install <machine>`:
1. builds, signs and verifies the binary;
2. copies it to a temporary file beside `~/.local/lib/halcyon/<version>/` and moves it into place;
3. switches the `current` link;
4. writes the user units;
5. restarts `halcyond` only.

Each install is an explicit owner action.
- **Linux:** keeping work running while nobody is logged in needs `loginctl enable-linger`, which needs `sudo`. Halcyon prints that step and never runs it.
- **macOS:** `halcyond` runs as a background LaunchAgent.

## Privacy and diagnostics

- Prompts, transcripts, tool output and diffs stay on the owning machine. The Mac shows them on demand and keeps none.
- Activity records only a controlled vocabulary: job started, ended or failed; escalation raised; limit state changed; machine connected. No prompts, paths, titles or account names.
- `halcyon status` shows, for each machine:
  - the daemon and protocol versions;
  - the journal position;
  - runners;
  - recent commands with their outcomes;
  - limit states per account;
  - the last errors.

  Logs are bounded and rotated.
- No credentials, transcripts or ledgers go in Git.

## Traceability

| Requirement | Where |
| --- | --- |
| HAL-01, one writer per mutation class | Each ledger has one writer, its machine's `halcyond` |
| HAL-02, failure cannot prove absence | An unknown probe is never "dead". Gaps get a snapshot. Stale revisions are refused |
| HAL-07, local and redacted evidence | Content stays on its machine. Activity uses a controlled vocabulary |
| HAL-08, the same semantics for people and agents | One protocol and CLI with JSON receipts for the owner, the UI and agents |
| HAL-10, independent allocation of compute | Capacity holds, the reserve, slots for local models |
| HAL-11, scoped remote agents and session recovery | Scopes, Contexts, runners outside the daemon, journal catch-up, escalations |
| HAL-14, bounded cost | Proposed budgets below. Per-Context limits |

## Stages

1. **Scopes.** Templates, `halcyon scope new | list | check` and the registry, on the Mac only and with no daemon. Fixtures use temporary roots and two independent Contexts.
2. **Daemon.** The Swift check, then `halcyond` with the protocol, journal, status and the Mac's aggregator. Installed on the Mac and one Linux machine with approval. Read-only.
3. **Sessions.** The tmux unit, `halcyon open`, account homes and sign-in, hooks and session state, and surviving a daemon restart. This replaces `rwork` for daily use.
4. **Headless jobs.** Ledgers, runners outside the daemon, the three adapters, approvals, escalations, and manual and scheduled triggers.
5. **Capacity.** Signals, limit states, admission with the reserve, switching with the toggle, and calibration.
6. **Responsibilities and effects.** Event triggers, cases, the authority ladder and mediated pushes.
7. **Mac surfaces:**
   - an on-demand Ops window in Rooftops;
   - a bar count of escalations;
   - a launcher prefix for scopes and sessions;
   - Settings pages for Contexts and machines.

## Targets and verification

**Offline checks** use no live desktop, network, real agent or credentials:
- unit tests for the state machines, admission, schedule fires and the scope check;
- a fixture agent that speaks stream-json, the Codex app-server protocol and ACP;
- protocol cases for truncation, gaps, duplicates, oversized frames, stale revisions and replayed idempotency keys;
- a crash at every transition: the daemon killed, a runner killed, the journal reopened;
- two independent Contexts, with checks that nothing crosses between them.

**Isolated live trials,** with approval: a disposable scope on one Linux machine, a disposable tmux server, and one real account the owner chooses.

**Proposed budgets:**
- `halcyond` uses under 30 MB of memory when idle.
- No timer is faster than the 5 s ping while a client is connected, and none runs while idle.
- After a reconnect, it catches up 10,000 journal events in under 2 s.
- An admission decision takes under 10 ms.

## Defaults the owner can change

| Default | Value |
| --- | --- |
| Push and merge policy in new scopes | None |
| Background reserve | Stop at 70% of a five-hour window and 80% of a weekly window |
| Retries | 3, then escalate |
| Schedule overlap | Skip |
| Switching | Automatic for headless jobs. The owner confirms inside a running session |
| Unattended approvals | Wait 24 h, then deny |
| Rung for headless jobs | R3, propose |

## Open

The five open decisions in the [spike](spike.md#open-decisions) appear above as recommendations: agent adapters, the reserve, preemption and parallel attempts, the daemon language, and where escalations wait. Approving this proposal would accept them as defaults.

Deploying `halcyond` beyond the Mac is new. The owner decides whether the standing approval to deploy Halcyon builds also covers an enrolled machine after its first install.
