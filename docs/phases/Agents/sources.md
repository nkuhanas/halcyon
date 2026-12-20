# Agent operations · prior art register

[Proposal](README.md) · [Spike](spike.md)

On 2026-12-19 and 20, we made shallow, read-only clones and fetched documentation pages. No code from any clone was run, nothing was installed, and nothing was signed into. Citations give `path:line` relative to each repository at the commit shown.

"Not recorded" means the commit was not captured. Licence lines list only what was checked in that repository. Statements marked *draft* describe design proposals in the source project, not shipped behaviour.

## Command centers and daemons

| System | Commit · licence | What to take | Key citations |
| --- | --- | --- | --- |
| Paseo | `7e3a1cae` (v0.22.1) · Apache-2.0 | Provider interface; append-only timeline per agent, keyed by epoch and sequence, with paged catch-up; directory sync by generation and tombstones; protocol compatibility rules; SSH `-W` arguments; several connection candidates per stable server ID; presence-aware notifications. **Avoid:** agents die on daemon restart, resume is off by default, the loopback listener has no password | `packages/server/src/server/agent/agent-sdk-types.ts:876,1067`; `docs/timeline-sync.md:29-107`; `docs/agent-lifecycle.md:15-34`; `docs/protocol-compatibility.md:9-30`; `packages/protocol/src/ssh-transport.ts:83-101`; `SECURITY.md:57-63` |
| Happier | `3eed8f92` · MIT | Detached runner per session with marker files; tables classifying limit and sign-in errors; usage endpoints; isolated home per agent; switching at turn boundaries with rate limits; replay brief when switching agents; leased automation runs that produce sessions; SSH bootstrap with pinned host keys. **Avoid:** the relay is required, an account-wide key is copied to hosts, a peer listener on every interface, OAuth token refresh | `apps/cli/src/daemon/startDaemon.ts:4825-4831`; `apps/cli/src/daemon/sessionRegistry.ts:20-60`; `apps/cli/src/backends/claude/connectedServices/mapClaudeRateLimitEventToUsageDetails.ts:513-561`; `packages/protocol/src/connect/connectedServiceSchemas.ts:577-622`; `apps/server/sources/app/automations/automationClaimService.ts:32-99` |
| Codex app-server daemon | not recorded · Apache-2.0 | Lifecycle commands that print one JSON object; re-sending pending approvals on resume; recording turns interrupted by a managed restart. A precedent only | `codex-rs/app-server-daemon/src/lib.rs:88-113`; `thread_lifecycle.rs:1411-1419`; `daemon_thread_recovery.rs:31-49` |
| Zed remote server | not recorded · GPL-3.0-or-later | Patterns only: probe, versioned binary, ControlMaster reuse, ack and replay buffer | `crates/remote/src/transport/ssh.rs:216-228,792-870,1087-1213` |
| mutagen | not recorded · MIT (`sspl/` is SSPL) | Install path per version, connect before installing, magic bytes before the version exchange | `pkg/agent/dial.go:36-180`; `pkg/agent/install.go:17-110`; `handshake.go:12-27` |
| distant | not recorded · MIT or Apache-2.0 | Resend after reconnect from sent and received counters | `distant-core/src/net/common/transport/framed.rs:461-501` |
| agent-deck | not recorded · MIT | Mapping hook events to statuses; headless tmux control pipe. **Avoid:** injecting into global agent config, issue #1200 | `cmd/agent-deck/hook_handler.go:465-520`; `internal/tmux/controlpipe.go` |
| Wolfpack | not recorded · MIT | Ranking status sources by authority; separating the PTY broker from the server unit | `src/server/agent-status.ts:144-155`; `src/cli/service.ts:367-372` |
| Claude Squad | not recorded · AGPL-3.0 | Patterns only. Its screen scraping is fragile | `session/tmux/tmux.go:244-266` |

## Agent interfaces

| System | Version · licence | Notes |
| --- | --- | --- |
| Agent Client Protocol | schema 1.26.0 (2026-12-16) · Apache-2.0 | v1 is stable and stdio only; v2 is a preview. `session/load` replays history and `session/resume` does not. `quota/*` and `providers/*` are unstable. The remote transport is a draft RFD |
| claude-agent-acp | 0.118.1 · Apache-2.0 | On the Agent SDK. Supports load, resume, list and a model config option, and builds `quota/status` from `rate_limit_event` |
| codex-acp | 2.16.1 · Apache-2.0 | Spawns its own app-server. A chat stays with the provider it was created on |
| Gemini CLI `--acp` | not recorded · Apache-2.0 | Load but no resume or list. A 429 carries no reset time. Its OAuth item has a fixed Keychain name (`code_assist/oauth-credential-storage.ts:16-17`) |
| OpenCode `acp` and `serve` | v2.6.5 · MIT | Replayable session log (`?after=<seq>`); native credential pool API |
| goose `acp` | not recorded · Apache-2.0 | Load but no resume |
| Claude Code | proprietary | Headless stream-json, hooks, statusline `rate_limits`, `CLAUDE_CONFIG_DIR`, credential precedence, the [legal page](https://code.claude.com/docs/en/legal-and-compliance) |

## Orchestration, ledgers and identity

| System | Commit · licence | What to take | Key citations |
| --- | --- | --- | --- |
| Symphony | `be10a1b7` · Apache-2.0 | Issue → attempt → session; claim states separate from tracker states; reconcile before dispatch; stall timeout; secret variables stripped before exec; moving host after side effects counts as a new attempt. **Avoid:** in-memory scheduler, Codex-only coupling | `SPEC.md:231-267,637-676,800-835,1310,2286-2291`; `elixir/lib/symphony_elixir/codex/app_server.ex:221-250` |
| GitHub Agentic Workflows | `859df481` · MIT | Safe outputs (read-only agent, typed bounded writes applied by separate jobs); work queue (Work, Claim, Dispatch, Completion); `noop` and `report_incomplete`; failure rollup per cause; `tracker-id`. **Avoid:** Actions as scheduler, LLM threat gate, prose state machines | `docs/src/content/docs/introduction/architecture.mdx:145,361`; `reference/work-queue.md:10-170`; `reference/safe-outputs.md:1552,2116`; `pkg/workflow/agentic_engine.go:355` |
| Beads | `d021f43` (1.4.0) · MIT | Claim separate from lease; ready computed from blocking dependencies; gate nodes; grace period longer than the sync interval; charter keeps it out of orchestration. **Avoid:** multi-master merge workarounds | `internal/storage/issueops/claim.go:156-170`; `lease.go:21-80,884-929`; `docs/core-concepts/dependencies.md:52-224`; `engdocs/PROJECT_CHARTER.md:29-42` |
| Gas City | `ceb401f` (1.5.3) · MIT | Agent as pure configuration; session adoption; orders recorded before dispatch; crash-loop quarantine; an unknown probe never means dead. *Draft:* transient retries, worker and transport split | `internal/runtime/runtime.go:527-587`; `engdocs/architecture/orders.md:29-61`; `engdocs/architecture/health-patrol.md:28-152` |
| Gas Town | `c781c12` (1.2.1) · MIT | Identity, sandbox and session layers; durable mail versus nudge. **Avoid:** agent supervisors, Keychain swaps, screen-scraped limits | `docs/concepts/polecat-lifecycle.md:96-114`; `docs/concepts/heartbeats.md:3-55`; `internal/quota/executor.go:33-38` |
| Paperclip | `4a0f9b3` · MIT | Budget policies with a reserve per run; unknown cost blocks; checkout bound to a run; routine concurrency and catch-up policies. **Avoid:** org charts, permissive defaults, shipping keys to runtimes | `docs/guides/board-operator/costs-and-budgets.md:137-230`; `packages/shared/src/constants.ts:820-889`; `doc/AGENT-IDENTITY.md:50-55` |

## Durable execution and schedulers

| System | Commit · licence | What to take |
| --- | --- | --- |
| Temporal API | not recorded · not checked | Retry policy fields; four timeouts; cancellation on the heartbeat reply; heartbeat details handed to the next attempt; schedule overlap, jitter, catch-up, pause and backfill (`temporal/api/common/v1/message.proto:91-106`, `enums/v1/schedule.proto:13-37`, `schedule/v1/message.proto:179-298`). **Avoid:** deterministic replay of workflow code |
| River | not recorded · not checked | Snooze without spending an attempt; unique-job options; rescuer; discarded state (`error.go:43`, `insert_opts.go:159-226`). Its SQLite driver is early |
| Kueue | not recorded · not checked | Admission checks that return Ready, Retry with `requeueAfterSeconds`, or Rejected; borrowing only inside a cohort; lending limit as reserve ([cluster queues](https://kueue.sigs.k8s.io/docs/concepts/cluster_queue/)) |
| Hatchet, DBOS, Inngest, Trigger.dev | not recorded | Concurrency keys, debounce, sticky assignment, slot cost; one owner per agent session; never re-run an interrupted command |
| Slurm, HTCondor, Nomad, systemd timers | documentation | Dependency conditions, recurring reservations, preemption with a grace period, two-sided matchmaking, `Persistent=` catch-up |

## Maintenance and incidents

| System | Commit · licence | What to take |
| --- | --- | --- |
| HolmesGPT | `72ab2fa` · not checked | Read-only RBAC; remediation as a separate server with tools that require approval; unattended approval fails closed; signed approvals; strict check results. Skills replaced runbooks |
| Alertmanager | `448acfe` · not checked | Group, wait, interval and repeat; inhibition; a cap on groups; silences carrying author, comment and time range |
| Grafana OnCall | `af0fbd4` (archived) · not checked | Unique open grouping key; escalation policy frozen on the case; capped repeats |
| Renovate | `55504c7` · not checked | A schedule that gates rather than triggers; PR concurrency and hourly limits; approval checkboxes; release-age delay |
| OpenHands resolver, SWE-agent | `baa2f45` (archived), `3ea751c` · not checked | Patch from a sandbox; publish only on success; recheck before opening a PR. **Avoid:** a write token inside the sandbox, LLM self-assessment |

## Providers and local inference

| System | Licence | Notes |
| --- | --- | --- |
| Bifrost | Apache-2.0 | One Go binary; weighted key pools; budgets on a single node. **Avoid:** subscription mode, because it forwards OAuth tokens |
| LiteLLM | MIT, except `enterprise/` | Fixed cooldown, not tied to provider resets. Malicious PyPI releases 1.82.7 and 1.82.8 (March 2026) |
| new-api | AGPL-3.0 | A reseller console, out of scope |
| llama.cpp `llama-server` | MIT | OpenAI and Anthropic routes; router mode; `--api-key`; `--metrics` |
| Ollama | MIT | MLX backend on Apple Silicon. Whether its local API needs auth was not verified |
| vLLM, SGLang | Apache-2.0 | Linux GPU serving; a `/v1/messages` route |
| models.dev | MIT | TOML catalogue; the v2 API is experimental |

The [OpenAI terms](https://openai.com/policies/terms-of-use/) (effective 1 Jan 2026) and the [Anthropic consumer terms](https://www.anthropic.com/legal/consumer-terms) (effective 8 Oct 2025) were checked for the passages the spike quotes.
