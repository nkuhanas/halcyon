# Agent operations · proposal

**Status · built on this Mac.** [D57](../../../deltas/HAL-DELTA-0036.md) records the owner's decisions, including the 2026-12-19 review this revision answers, the answers to it, and the 2026-12-20 answers that approved the full build on this Mac. [The full build](../../../deltas/HAL-DELTA-0036.md#full-build-on-this-mac--2026-12-20) lists what was built, where it differs from this design, and what is not built yet. The [spike](spike.md) and the [prior art register](sources.md) hold the research. The protocol contract is [operations-v1.schema.json](operations-v1.schema.json). Halcyon also [runs on Linux](../../../deltas/2026-12-21T08-12-15Z-linux-machines.md). Installing on each further machine needs owner approval.

Halcyon is an operator control plane for the owner's machines.
- **What it owns.** Deterministic operational semantics: attribution, credential routing, lifecycle, provenance, observability and recovery.
- **Who operates it.** The owner today, and later any agent the owner delegates to. Both issue the same operations through the same protocol.
- **What it never does.** Decide what work to do, judge results, or supervise what an agent does to a system.

The model rests on four ideas:
- **Machines own their work.** Every machine runs a Halcyon daemon that holds its records and runs its work. The Mac shows every machine and sends commands. It is the only graphical command center, not the only source of commands.
- **Scope and Context.** Work belongs to a scope, one of the owner's provenance repositories. It runs under that scope's Context, which fixes the accounts it may use.
- **Neutral execution.** Coding agents in terminals are one way to run work. Provenance, machine, executor, environment, job, attempt and session stay separate. Maintenance on a live host and headless application runtimes therefore fit the same contracts, and so, later, does a computer-use agent in a leased part of the Mac's desktop.
- **Recoverable by a stranger.** The main acceptance test: an entirely fresh agent, given a scope and Halcyon's evidence, can reconstruct an incident. That means what happened, when, why, under whose authority, against which revision, with what effects, and how to recover.

This is the first Halcyon component that runs away from the Mac. It replaces the dotfiles `rw` stack for remote terminal sessions.

## Model

| Term | Meaning | Rule |
| --- | --- | --- |
| Principal | Whoever issues an operation: the owner, a delegated agent, or a schedule or responsibility acting for the principal that created it | Recorded on every command and record, with how it was identified |
| Delegation | A durable, revocable record from the owner giving a principal operations over named Contexts, scopes and machines | Only the owner issues one. Each use is checked against its current revision |
| Grant | The expiring authority one attempt or connection holds, derived from a delegation | Ends with its attempt. Never wider than its delegation |
| Context | The hard boundary for accounts and work, such as personal or work | Nothing references, borrows or fails over across Contexts |
| Scope | A git repository with `SPEC.md`, `AGENTS.md`, `CONTRIBUTING.md` and `deltas/` | Names exactly one Context. Scopes do not nest. Its operating policy decides how its work runs |
| Identity | The persistent execution identity assigned to a scope | Holds no credential, model or session. Records its work only in its scope. Acts as a principal only through a delegation |
| Machine | The execution target: a Mac or Linux host running `halcyond` | Holds its own records and runs its own work |
| Account | One vendor sign-in or API key in a Context, with its own config folder on each machine | The owner signs in through the vendor's flow. Halcyon never holds the credential |
| Executor | How an attempt runs. Built: a harness (an agent's headless runtime, through an adapter) or a terminal (an agent or shell in tmux). Allowed for later: desktop and process | Chosen per job |
| Environment | Where an attempt works: a worktree, the scope's own checkout, or the live host. Allowed for later: a desktop allocation | Decides what Halcyon can observe and keep apart |
| Job | A durable unit of work in one scope on one machine | Bound to its machine. Its outcome is recorded, never inferred |
| Attempt | One execution of a job | Fixes its machine, executor, harness version, account, environment and session for its whole life. Changing any of them starts a new, linked attempt |
| Session | An execution resource: a live agent conversation, a terminal, or both | Has its own lifecycle, with or without a job. Attaching or detaching never affects work |
| Responsibility | A standing producer of jobs for a scope, with a trigger | Acts on its creator's delegation, checked again at each trigger |
| Escalation | A record waiting on a principal | Never takes focus. Acceptance is never inferred |

**How they relate.**
- A job belongs to one scope and one machine.
- Each attempt runs the job with one executor, in one environment, under one account of the scope's Context, possibly inside a session.
- A session can outlive an attempt, and the next attempt can resume it.
- A session the owner opens interactively has no job.

**Agreement with SPEC.** [SPEC §5](../../../SPEC.md#5-authority-concurrency-and-remote-work) already asks Halcyon to represent project, task, agent, host, session, pane, terminal, allocation, pending decision and evidence separately. In this model:

| SPEC §5 term | Term here |
| --- | --- |
| Project | Scope |
| Task | Job |
| Agent | Identity |
| Host | Machine |
| Publisher principal ([remote.md](../G0.T/remote.md)) | Principal |

The delta that accepts this proposal would bring this vocabulary into SPEC §5 and the glossary.

## Operators

**Identifying the principal.** Every Context runs under one Unix user, so this is attribution, not authentication: a determined process running as that user can pose as another principal. `halcyond` records how it identified each caller:

| Caller | Identified by | Attributed to |
| --- | --- | --- |
| A process inside an attempt | Membership in the attempt's runner: its systemd unit on Linux, its process tree on macOS | That attempt's identity and grant, whatever the caller claims |
| An enrolled agent | The key file the owner issued when enrolling it in the Mac UI | That agent |
| The Mac UI | Halcyon's own windows | The owner |
| Anything else, through the CLI | — | The owner. An agent the owner starts outside Halcyon counts as the owner until the owner enrolls it |

**Delegations.**
- A delegation names its holder, the operations it allows, its bounds (Contexts, scopes, machines), and an expiry, or none for a standing one.
- **Operations** come from one catalog shared by the CLI, the Mac UI and agents (HAL-08): observe, submit, edit, pause, cancel, open sessions, manage schedules and responsibilities, answer escalations, and change a scope's operating policy.
- **Grants.** An identity holding a delegation receives an expiring grant for each of its attempts. This keeps SPEC §5's "expiring, task-scoped profile" while the delegation itself stays in force.
- **Changes** take effect at the next command. Admission and dispatch both check the current revision, as in [SPEC §3](../../../SPEC.md#3-architecture).

**Owner only.**
- **Never delegated:**
  - issuing, widening or revoking delegations, so no principal can raise its own authority ([P0-04 §6](../../discovery/P0-04-control.md#6--authority-attribution-and-coordination));
  - recording owner decisions, which D57 takes only from the owner's own words;
  - signing in to accounts.
- **Owner only unless explicitly delegated:**
  - enrolling machines;
  - installing or upgrading `halcyond`;
  - changing Context settings;
  - pausing and resuming everything.
- **Within its delegation,** any principal may cancel or pause work.

**Answering escalations.**
- An escalation goes to the principal the scope's operating policy names, the owner by default.
- Any principal whose delegation covers the request may answer it. An answer grants no more than the answering principal holds.
- A request to accept a result as an owner decision goes only to the owner.

**Where operators connect.** They use the same protocol: on the Mac's socket to reach every machine, or on one machine's socket to reach that machine. Reaching other machines from a Linux machine is deferred.

## Scopes

**Create.** `halcyon scope new <slug> --context <id> [--in <folder>] [--remote <url>]` makes `<root>/scopes/<slug>`, or `<folder>/<slug>` in a folder that exists:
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

- **Status:** proposed | accepted | in progress | applied | rejected | superseded by `deltas/<file>`
- **Owner decision:** the owner's words and the date, or "pending"
- **Authority:** who made or requested the change, under which policy or delegation
- **Base revision:** the commit the change starts from
- **What:** the SPEC sections or behaviour that change, before and after
- **Why:** the request or reason
- **Effects:** consumers, compatibility and migration
- **Evidence:** checks run and their results, and Halcyon job or attempt references, kept apart from the decision
- **Rollback:** how to undo it
```

The status values mean:
- **proposed:** a draft still being worked out with the owner.
- **in progress:** an agent is already implementing it.
- **applied:** the change has taken effect. The Owner decision line says whether the owner has reviewed it.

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

**Registry.** A scope's Context, identity and operating policy are machine-local settings, not files in the repository. A shared work repository therefore carries nothing Halcyon-specific beyond the four files and its deltas.

## Contexts and accounts

**Separation.** A Context is strict routing and configuration separation, not operating-system isolation.
- Each account has its own config folder.
- Each Context has its own settings and records.
- `halcyond` launches every attempt in an environment it builds itself.

All of it runs as one Unix user, so any process can still read whatever that user can read.

Each machine keeps one settings file per Context, holding no secrets:
- **Linux:** `~/.config/halcyon/contexts/<id>.json`
- **macOS:** `~/Library/Application Support/Halcyon/Agents/contexts/<id>.json`

Each file lists:
- **Accounts:** ID, vendor, and kind (subscription, API key or local). It also says whether this machine may run the account's background work: one machine by default, and the Mac warns when two machines claim the same account.
- **Credential routes:** per-tool config homes, described below.
- **Scopes:** path, identity, operating policy and responsibilities.
- **Capacity:** the reserve per window, and whether switching is on.

**Account homes.** `halcyond` creates a folder for each account under its state directory, and launches the agent with the vendor's variable pointing at it:

| Agent | Variables | Note |
| --- | --- | --- |
| Claude Code | `CLAUDE_CONFIG_DIR` | macOS Keychain items are keyed per folder |
| Codex | `CODEX_HOME` | The keyring entry is keyed per home |
| Gemini CLI | `GEMINI_CLI_HOME` and `GEMINI_FORCE_FILE_STORAGE=true` | Without the second, all accounts share one Keychain item |
| OpenCode | `OPENCODE_CONFIG_DIR` and `OPENCODE_DB` | Credentials live in its database |

Within one Context, accounts of the same vendor may share the vendor's transcript folder, so a session can resume after a switch. Nothing is shared across Contexts.

**Credential routing.** `halcyond` runs as a systemd user unit or a LaunchAgent, not from the owner's shell. It builds each attempt's environment from an allowlist: locale, `PATH`, the account's variables and the scope's credential routes. Three qualifications apply:
- **Removal covers only the environment.** The owner's SSH agent, cloud keys and tokens are not passed in. A tool can still find credentials at its default paths or in the login Keychain: `~/.ssh`, `gh`'s config, git credential helpers, cloud CLI folders.
- **Routes redirect, they don't lock.** A Context can name per-tool config homes: `GIT_CONFIG_GLOBAL`, `GH_CONFIG_DIR`, `DOCKER_CONFIG`, `AWS_CONFIG_FILE`, `KUBECONFIG` and so on. A scope's policy picks which ones its attempts receive. A route makes the right credential the default one. It doesn't hide the others.
- **tmux.** The Halcyon tmux server sets `update-environment` to empty. Otherwise, attaching from a client that carries a forwarded SSH agent would pass that agent into new windows.

**Effective account.** An agent may use a credential other than the one Halcyon routed. Two examples: an `ANTHROPIC_API_KEY` that reached the process, or a key helper named in the scope's own Claude settings. Each attempt therefore records both the routed account and what the harness reports at start:
- **Claude:** the init message gives the key's source: environment variable, key helper, Console login, or `none` for a claude.ai login. A source that doesn't match the routed kind fails the attempt before any work. Which claude.ai account is signed in is recorded as unverified.
- **Codex:** the app-server reports the account through `account/read`, and a mismatch fails the attempt the same way.
- **Others:** a harness that reports nothing leaves the account recorded as unverified.

**Sign-in.** `halcyon account login <context> <account> [--machine <m>]` opens Ghostty on the Mac, connected to that machine, with a shell already set to the account's home.
- The owner runs the vendor's own login there. API-key accounts too: Claude's `apiKeyHelper` or console login, `codex login --with-api-key`, Gemini's settings.
- Halcyon then reads only whether the account is signed in, through the vendor's status command where one exists.
- It never reads, stores, refreshes or proxies the credential.

**Switching.**
- It happens only on a limit or sign-in signal the provider reported, inside the job's Context.
- A switch ends the attempt as switched and starts a new attempt on another account, linked to the old one.
- With the same harness and a shared transcript folder, the new attempt resumes the agent's own session.
- Otherwise it starts fresh with a continuation note that Halcyon writes from records alone: the job's instruction, the environment's branch, commits and uncommitted changes, the previous attempt's outcome, and where its archived transcript is. Halcyon adds no summary of its own.
- Switches count against the job's infrastructure retries, and a window the provider reports as full is never retried before its reset.
- Switching is automatic for headless jobs while the Context's toggle is on. In an interactive terminal session, a new session starts on another account only when the owner confirms.

## Work

**Executors.**
- **Harness:** an agent's headless runtime, through an adapter. Claude Code in headless mode with `--output-format stream-json --input-format stream-json`, and `codex app-server` over stdio, qualify first. ACP v1, for Gemini, OpenCode, goose and others, follows once those two pass.
- **Terminal:** an agent or a shell in a tmux window on the machine's own server.
- **Allowed for later, not built:** desktop, a computer-use agent working in a leased part of the Mac's desktop; and process, a program with no agent. Where an application has a headless runtime, prefer it to driving its interface.

Every adapter maps to one internal interface: start or resume a session, prompt, cancel, permission request, update, end of turn, limit signal. Machines need no Node.

**Environments.**

| Environment | For | What Halcyon observes | Concurrency |
| --- | --- | --- | --- |
| Worktree | Concurrent software work | Branch `halcyon/<job>`, commits, uncommitted changes | One attempt per worktree. Kept under Halcyon's state directory |
| Checkout | Work in the scope folder itself, such as recording machine maintenance | Commits and uncommitted changes in the scope | One attempt at a time per scope |
| Host | Live operations, such as restoring a service | The scope's commits and deltas. Effects on the system are the agent's assertions, or unknown | Named claims the job declares, such as `service:nginx` |
| Desktop (later) | A computer-use agent | Receipts from the desktop broker | The broker's allocation and attention leases |

The desktop environment would reuse the allocation leases and attention tickets in [packages/delegation](../../../packages/delegation/Authority.swift). Its identity fields `project`, `task` and `attempt` map to scope, job and attempt.

**Sessions** replace `rwork`. `hal`, short for `halcyon open`, opens a scope's sessions as tabs and creates no job. `halcyon open <scope> [--agent claude|codex|shell|ssh] [--account <id>] [--host <ssh host>]` opens one without asking:
- **Choosing:** `hal` fills the terminal and starts on the machines, when there is more than one. Across the top are the machines that `machine.json` names (its optional `hosts` maps a machine's name to the SSH host to reach it by) and how many tabs wait. Below are this machine's scopes, with a dot for each open tab, and what the chosen scope has open or can open, with a bar for each account limit. Arrows or `h j k l` move, Enter chooses, Esc goes back up to the machines, `/` finds, `n` goes to new tabs, `e` shows the scope's deltas, `1`–`9` open a tab, `w` opens the first tab that waits, `x` closes one after asking, Tab switches to Contexts, and `q` leaves. It reads `halcyond` every two seconds while it shows. Leaving a tab comes back to this screen. `hal <scope>` returns straight to that scope's open tabs. An unknown account is refused, never replaced by another.
- **Between machines:** another machine's `hal` takes the same window and gets the same list of machines, so Esc leads back and any other machine is one step away. It never connects onward itself: its exit status tells the first `hal` where to go (`Fleet` in [Screen.swift](../../../apps/cli/Screen.swift)). An older `hal` there ignores the list, and `q` leads back.
- **Look:** `hal` and the bar in a tab use only the terminal's 16 colours. On the Mac, `hal` loads the desktop theme into those colours and the background, follows theme changes, and gives the terminal its own back when it ends. Tabs on another machine follow too. Claude and Codex draw their own screens.
- **Making:** **new scope** at the end of the scopes picks a folder from `/` down, makes folders on the way, then asks for the scope's name and its Context, as `scope new --in` would. Tab lists the Contexts: each one's accounts, who is signed in, and its scopes. There, Enter on an account opens its sign-in, **Claude account** and **Codex account** add a subscription account and open its sign-in, Enter on a scope moves it to another Context, and **new context** makes one. `hal` does not delete or rename a Context.
- **Connecting:** while SSH connects to another machine, the screen stays and says so, so a key or Touch ID prompt never meets a blank window.
- **Lost connections:** the Mac's relay asks the other machine's relay every 5 seconds whether it is there. When a question has waited 8 seconds for an answer, the last line says so, and `Ctrl+C` leaves at once. If the answer comes, the tab draws itself again. After 30 seconds, or when SSH ends by itself, `hal` resets the terminal and says that the connection is lost. A machine with a key-only alias in `hosts` is tried again by itself, waiting up to 15 seconds between tries. Any other machine can want Touch ID, so it gets 120 seconds to come back and is only tried again on Enter. After a new connection, the window goes back to the scope whose tabs it showed. Tabs keep running throughout. `logs/connections.log` beside `machine.json` on the Mac says when a connection was lost, and whether SSH had ended or nothing answered. Both machines need this version. With an older one on the other side nothing is asked, and only SSH's own end is noticed.
- **Icons:** Nerd Font icons from its Material Design set mark machines, scopes, Contexts and kinds of tab. Ghostty draws them without a patched font.
- **Own window:** the WM action `app.halcyon` opens `hal` in a Ghostty window without a title bar. The launcher lists it as **Agents and machines**.
- **Prefix:** `Cmd+Q` in a tab is tmux's prefix. In Ghostty on the Mac, the owner's key map turns the physical chord into `Ctrl-b`, which is what tmux receives. Press it, let go, then press the next key. Without such a map, through Moonlight included, press `Ctrl-b`. The bar names the chord that `prefix` in `machine.json` gives (`"prefix": "Cmd+Q"`), and `hal` takes it along to another machine's tabs. Without it the bar shows tmux's own name, `C-b`.
- **Tabs:** `Cmd+Q` then `n` or `c` offers new tabs over the current one: any account, a shell or SSH. This replaces an `n` or `c` from the owner's own tmux settings, in Halcyon's tabs only. Each tab is its own session with its own account, and never inherits another tab's. The bar shows the scope and its Context, each tab by its account, a mark on tabs that wait, and the scopes they are in.
- **Deltas:** `Cmd+Q` then `e` lists the scope's deltas over the current tab, and `e` does so in `hal`. They are grouped by status, open work first, then newest first. `/` finds by title, file name or status. Enter opens one in nvim in its own tab at the scope root, and the tab closes with nvim. The [template](../../../deltas/TEMPLATE.md)'s statuses are the only labels: `proposed`, `accepted`, `in progress`, `applied`, `rejected` and `superseded`. A draft is `proposed`. A delta in other words is under **Not standard**, with those words beside it, and one without a status line under **No status**. Nothing is guessed. `halcyon scope check` reports deltas added since adoption whose status is not standard.
- **Where it runs:** each session is a tmux window on the machine's own server, `tmux -L halcyon`, at the scope root, with the account home set. The windows of a scope share one tmux session. The ledger records the scope, account or host, and the agent's own session ID.
- **SSH:** hosts come from the `Host` names in the owner's SSH config, the hosts used before, or typing one. The owner's own `ssh` does the rest, and only the owner can open one. A dropped connection keeps its tab: Enter reconnects and Ctrl-C closes it. What runs on the other machine outside a multiplexer there ends with the connection.
- **Attaching:** `Cmd+Q` then `d` leaves every tab running and goes back to `hal`. A second terminal on the same scope gets its own view, so each can show a different tab. For another machine, `hal <machine>` attaches in the same terminal, through the owner's own SSH command. `halcyon sessions` lists every tab.
- **State:** comes from pane liveness and from hooks set for each launch. For Claude, these are `--settings` hooks that call `halcyond hook`. Halcyon never edits the owner's global agent settings. A session waiting for input while detached raises an escalation.
- **Evidence:** the agent's transcript is archived when the session ends, as it is for an attempt.
- **Usage:** Claude's `rate_limits` reach Halcyon through a statusline command set for each launch. It passes the line on to the owner's own statusline.
- **Clipboard:** copied text goes through tmux and Ghostty with OSC 52.
- **Pasted images:** `Ctrl+V` in a Claude or Codex tab on another machine attaches an image copied on the Mac: a picture, or one image file. The Mac's `hal` runs its SSH connection in a [relay](../../../integrations/process/Relay.swift) that acts on nothing but that key. It sends the image among the keys of that connection, so nothing connects or asks for approval again. `halcyon relay` on the other machine keeps it in `~/.cache/halcyon/pasted`, private and emptied of files older than a day, then pastes the file's path. The other machine cannot ask for the clipboard. In any other tab, or when the clipboard offers text without a file, the key passes as typed. Keys pressed meanwhile wait. `logs/paste.log` beside `machine.json`, on either machine, says why an image was not pasted. Both machines need this version to open one from the other.

**Jobs.**
- A job names its scope, machine, executor, environment, instruction and deadline, and who created it and why.
- `halcyon run <machine> <scope> --prompt …`, a schedule or a responsibility creates one, and the machine's scheduler admits it.
- A job never moves to another machine. While its machine is unreachable, the Mac shows it as unreachable from the last records the Mac holds.

**Job states.**
- The main path is blocked → queued → running → succeeded, failed or cancelled. Side states are waiting on a principal, paused and cancelling.
- One transaction admits a job: it creates the attempt, takes the capacity hold and the environment's lock or claims, and queues the launch.
- Paused stops admission only. A deadline counts across all attempts.
- Each job has one live attempt at a time, and nothing preempts it.

**Attempt states.**
- The main path is admitted → starting → running.
- An attempt ends as one of: succeeded, failed, needs input, switched, cancelled, lost, launch failed, or start timeout.
- It counts as running only once the machine has journaled the runner's PID and process start time, and the agent's session ID.
- **Two retry budgets:**
  - **Work failures,** where the agent ran and failed, retry 3 times by default.
  - **Infrastructure failures** have their own budget, 5 by default, with backoff from 30 s to 30 min. They are: lost, launch failed, start timeout and switched.
  - Waiting for a quota reset spends neither budget.
  - Running out of either budget raises an escalation.

**Schedules.** Cron with a time zone, plus:
- an overlap policy: skip (the default), buffer one, cancel the other, or allow all;
- a catch-up window;
- jitter;
- pause.

Each fire is recorded as `schedule@nominal-time` before dispatch, so a restart cannot fire it twice.

**Responsibilities.**
- A responsibility names its scope, trigger, instruction, executor, environment and escalation route.
- It acts on its creator's delegation, checked again at each trigger. If that delegation has been narrowed or revoked, the trigger is recorded and blocked, and an escalation is raised.
- Stage 4 supports manual and scheduled triggers.
- Event triggers come later. Each event goes through a case:
  - a dedup key that is unique while the case is open;
  - grouping;
  - a cap that turns overflow into a single case that starts no agents;
  - a cooldown.

## Operating policy

This replaces the authority ladder.
- **What Halcyon owns:** the invariants of attribution, credential routing, lifecycle, provenance, observability and recovery. It imposes no universal opinion on what an agent may do to a system.
- **Where those opinions live:** the harness's own permission system, the scope's `CONTRIBUTING.md`, and the owner.

**Policy settings.** Each scope's operating policy is a machine-local setting with a revision number. It has three parts:

| Part | Sets | Default |
| --- | --- | --- |
| Harness mode | The permission mode each harness launches with: Claude's `--permission-mode`, Codex's sandbox and approval policy | The harness's own default |
| Approvals | Which principal receives a harness's permission requests, how long they wait, and the answer when they expire | The owner, 24 hours, then deny |
| Credential routes | Which of the Context's routes attempts receive | None beyond the agent account |

**Overrides.**
- Jobs and responsibilities may override any part.
- Every override and policy change is journaled with its principal.
- Each attempt's evidence records the policy revision and the values actually used.
- So a standing maintenance responsibility can restore a service unattended, if the owner configures its scope that way.

**CONTRIBUTING.md and SPEC.**
- `CONTRIBUTING.md` keeps its meaning. Agents read it for the scope's rules, including whether pushing or merging is ever allowed. Halcyon doesn't parse it.
- SPEC §5 asks for separate policy for credential use, privilege, destructive effects and external communication. The operating policy is that explicit, separate policy. Halcyon's part is only to start from conservative defaults.

**Dropped.** The rung ladder, the rule that production changes always need approval, and the mediated-effect subsystem. None comes back without a concrete operational requirement.

## Evidence and recovery

**Reconstruction is the acceptance test.** Given only a scope and Halcyon's evidence, a fresh agent must be able to say what happened, when, why, under whose authority, against which revision, with what effects, and how to recover. Pointers to vendor transcripts are not enough, because those folders are not durable: Claude Code deletes transcripts after 30 days by default.

**Evidence record.** For every attempt and session, `halcyond` writes to the machine's ledger. It keeps direct observation, agent assertion and unknown apart, as SPEC §5 requires:

| Question | Recorded |
| --- | --- |
| What | The job, the exact instruction given, the executor and the environment |
| When | Every transition, in wall-clock and monotonic time |
| Why | The principal and its stated reason, the schedule fire, or the triggering event |
| Authority | The principal and how it was identified; the delegation and grant revisions; the policy revision and the harness mode used; the routed and reported accounts; the credential routes given |
| Revision | The scope's commit at start, the environment's base, and the harness, adapter and `halcyond` versions |
| Effects | Commits produced, uncommitted changes saved as a patch, deltas added or changed, and the outcome. Effects outside the environment are the agent's assertions, from its delta and transcript, or unknown |
| Recovery | The base revision, the branch, the patch, and the delta's rollback if the agent wrote one |

**Transcript archive.** `halcyond` copies the agent's transcript into the machine's evidence store at every end of turn and when the attempt or session ends, and records its hash. Records are kept indefinitely. Transcripts and patches are kept for a set period, one year by default.

**Bundle.** `halcyon evidence <job | attempt | session | --since <time>>` writes a self-contained folder:
- a `bundle.md` that Halcyon renders from records with fixed templates;
- the records as JSON;
- the transcripts and patches.

It stays on the machine unless the owner copies it elsewhere.

**Not redacted.** By owner decision, evidence is kept as is. Everything stays on the owner's own machines and network, where a breach would expose the owner's operations whether or not anything was redacted. HAL-07 now reads "Keep evidence on the owner's own machines and bounded". Transcripts can hold secrets an agent printed, and they are kept as is too. Git and anything outside the owner's machines still carry no credentials or personal data.

**Recovery.**
- **Launch.** Admission journals the attempt with a launch nonce before anything starts. The runner starts as a transient user unit named from the attempt and the nonce: systemd on Linux, launchd on macOS. It then writes a marker holding its PID, process start time and the nonce. After a crash, `halcyond` places each attempt:

  | Found | Means | Result |
  | --- | --- | --- |
  | No unit and no marker | Nothing ran | Launch failed, no effects |
  | A unit but no marker | It may have run briefly | `halcyond` waits a short time, then stops the unit. The attempt is lost, with uncertain effects |
  | A marker | The runner is live | `halcyond` adopts it |

- **Adoption.** The runner owns the agent and its pipes, and appends every event to a spool file in the attempt folder. A restarted `halcyond`:
  1. checks the marker's PID and start time;
  2. reconnects to the runner's socket;
  3. replays the spool from the last offset it acknowledged.
- **Exit.** A runner writes its exit record before exiting. A dead runner without one leaves its attempt lost, with uncertain effects.
- **Uncertain effects.** Each job says what follows an uncertain end:
  - **retry:** the default for worktree and checkout, where the next attempt sees what changed;
  - **escalate:** the default for host.
- **Fencing.**
  - Locks and claims carry the holding attempt's generation, and Halcyon refuses records from an older one.
  - Stopping a Linux unit stops every process in it.
  - On macOS, processes that left the runner's process group may survive. A lost attempt's environment is therefore set aside until none remains.
  - Halcyon cannot fence a surviving process's writes to files.
- **Machines.** Each machine has an ID and a generation, and restoring its ledgers raises the generation. The Mac remembers the highest generation for each machine. If an older copy reappears, the Mac fences it: its commands are refused and it stops admitting work.

**Backup and restore.** These are separate from execution: a job still never moves.
- **Snapshot.** `halcyond snapshot` writes a consistent copy of the ledgers, using SQLite's online backup, plus the evidence store and the settings, without secrets. `halcyond` can take snapshots on a schedule, into a folder the owner's backup tool collects.
- **Restore onto the same machine,** after a rebuild:
  - the generation goes up;
  - unfinished attempts are marked lost, with uncertain effects;
  - each job's rule for uncertain effects applies.
- **Restore onto another machine** imports the history read-only. No work runs there.
- **Mac mirror.** The Mac keeps a full copy of each machine's records and evidence store, transcripts and patches included, as it follows the journals. A lost machine loses only what it had not yet sent.
- **Scope history.** Scope repositories keep their own remotes, so the deltas survive independently.

## Capacity

**Signals** come only from what agents and servers report:
- **Claude:** `rate_limit_event`, statusline `rate_limits` and the `StopFailure` hook.
- **Codex:** `account/rateLimits/read` through its own app-server.
- **Gemini:** its quota errors.
- **API keys:** rate-limit headers.
- **Local servers:** their metrics.

**No machine's ledger is authoritative.** A provider's window is shared by every machine, every interactive session and the vendor's own apps.
- The provider's latest report is the reference.
- Local holds cover only the background attempts this machine admitted since that report.
- Each window records its utilization, reset time, observation time and source.
- **Stale reports.** A report goes stale after ten minutes, or as soon as an interactive session starts on the account. While a report is stale, the account admits one background attempt, whose first report refreshes it.

**Limit state per account window:** available, warning, throttled until `retry-after`, exhausted until the reset, spend-capped, sign-in failed, or unknown.

**Admission.** Background work is admitted only if, for every window, used plus the estimate stays at or under the cap minus the reserve.
- **Reserve:** configurable per Context and window. By default, background work stops at 70% of a five-hour window and 80% of a weekly window, and parks when the provider warns.
- **Estimates:** start from history per scope and kind of job, and are calibrated against real attempts.
- **One background machine** per account by default, so two schedulers never race on one window.
- **Uncertainty is shown.** Every decision shows what it was based on and how old that was. A stale window shows as unknown, never as a precise remainder.
- **Local models:** capacity counts as slots per machine, not windows.

## Architecture

**Processes on every machine.**
- `halcyond` holds the ledgers, evidence store, scheduler, admission and triggers, and is the SSH endpoint. It can restart freely, because it owns no agent processes.
- Each headless attempt has one runner, in its own transient unit, with its marker and spool.
- `tmux -L halcyon -D` hosts terminal sessions under its own unit, and upgrades never restart it.

**On the Mac**, `halcyond` also aggregates:
- It keeps one SSH connection per enrolled machine, follows each machine's journal and keeps the full mirror.
- It serves the CLI, the UI and enrolled agents over a Unix socket with mode 0600.
- Desktop apps are its clients. The bar, WM and Input do not depend on it.

**Ledgers.**
- One SQLite file per Context per machine, in WAL mode, written only by that machine's `halcyond`.
- **Contents:**
  - jobs, revisions and attempts;
  - sessions;
  - schedules and their fires;
  - responsibilities and cases;
  - escalations;
  - delegations and policy revisions;
  - capacity observations;
  - evidence records;
  - an append-only journal.
- Archived transcripts and patches sit beside the ledger, in the evidence store.

**Protocol.** `ssh <machine> halcyond connect` bridges stdio to the daemon's socket. There is no network listener.
- **Opening:** a magic line, then a hello with the protocol minimum and maximum, features, machine ID, generation and journal epoch.
- **Transport:** newline-delimited JSON-RPC, a ping every 5 s, and the link counted dead after 15 s. The owner's SSH ControlMaster is reused through `ssh -G`.
- **Catch-up:** the Mac subscribes from a journal position (epoch and sequence). A new epoch, or a gap beyond retention, gets a snapshot instead.
- **Commands:** each carries its principal, a reason, an idempotency key and the revision it expects. The reply is a receipt in the [P0-04](../../discovery/P0-04-control.md#4--actions-and-operation-receipts) states: admitted, verified, denied, stale, superseded, failed or uncertain.
- **Contract:** the protocol is a JSON Schema contract in `contracts/`. Both ends are checked against it, so either end could be rewritten in another language.

**Packages.**
- `packages/operations`: the model, state machines, admission and policy. Pure, and testable offline.
- `packages/operations-protocol`: the messages generated from, or checked against, the contract.
- `integrations/agents`: the adapters and account homes.
- `apps/halcyond`: the daemon executable for Linux and macOS. The existing dependency check guards that its graph excludes AppKit.
- `packages/scopes`: the scope templates, discovery, the Context registry, the check and creation. Pure. Built in stage 1.
- `apps/cli`: the `halcyon` command. Built in stage 1.
- Reuse `packages/workflows` for tmux pane identity and Ghostty launches, and `packages/delegation` for leases when desktop environments arrive.

**Language.** Swift on both. The Linux build uses glibc with Swift's libraries inside, not the static SDK this section planned, as [the delta](../../../deltas/2026-12-21T08-12-15Z-linux-machines.md) records. The plan was Swift through the static Linux SDK, qualified within a fixed one-day time box. It had to deliver:
- x86_64 and aarch64 musl builds with FoundationEssentials, SQLite and `posix_spawn`;
- an acceptable binary size;
- runs on Debian 12 and Arch.

If it fails or overruns, Go. One language everywhere is not a requirement, because the schema contract keeps the two ends compatible.

**Install.** From the Mac, `tools/linux.sh install <machine>` does this for x86_64 Linux:
1. builds, signs and verifies the binary;
2. copies it to a temporary file beside `~/.local/lib/halcyon/<version>/` and moves it into place;
3. switches the `current` link;
4. writes the user units;
5. restarts `halcyond` only.

Each install is an explicit owner action.
- **Linux:** keeping work running while nobody is logged in needs `loginctl enable-linger`, which needs `sudo`. Halcyon prints that step and never runs it.
- **macOS:** `halcyond` runs as a background LaunchAgent.

## Privacy and diagnostics

- **Content stays on the owner's machines.** Instructions, transcripts, tool output, patches and diffs live in the owning machine's evidence store and in the Mac's mirror, unredacted.
- **Activity** records a fixed set of events: job started, ended or failed; escalation raised; limit state changed; machine connected.
- **`halcyon status`** shows each machine's:
  - daemon and protocol versions;
  - generation and journal position;
  - runners;
  - recent commands with their principals and outcomes;
  - limit states per account, with their age;
  - last errors.

  Logs are bounded and rotated.
- **Git** never holds credentials, transcripts, ledgers or evidence.

## Traceability

| Requirement | Where |
| --- | --- |
| HAL-01, one writer per mutation class | Each ledger has one writer, its machine's `halcyond` |
| HAL-02, failure cannot prove absence | An unknown probe is never "dead". Lost attempts have uncertain effects. Gaps get a snapshot. Stale revisions and old generations are refused |
| HAL-07, evidence on the owner's machines; recovery without the failing component | The evidence store and the Mac's full mirror stay on the owner's machines. Snapshots, restores and the mirror survive a machine's loss |
| HAL-08, the same semantics for people and agents | One catalog, protocol and CLI for the owner, the UI and delegated agents. Principals are recorded on every command |
| HAL-10, independent allocation of compute | Capacity holds, the reserve, slots for local models |
| HAL-11, scoped remote agents and session recovery | Scopes, Contexts, sessions as resources, runner adoption, journal catch-up, escalations |
| HAL-14, bounded cost | Proposed budgets below. Per-Context limits |
| SPEC §3, receipts and admission | Receipts in P0-04 states. Admission and dispatch recheck revisions |
| SPEC §5, principals, policy and separate representation | Delegations and expiring grants, the operating policy, and the model above |

## Foundational and deferred

**Foundational.** These are in the data model and protocol from the start, because adding them later would rewrite records:
- principals on every command and record, with how each was identified;
- the separation of scope, machine, executor, environment, job, attempt and session, with room for new kinds of executor and environment;
- attempts that never change once started, linked by continuation;
- the evidence record, the transcript archive and the bundle;
- launch nonces, runner spools and adoption, uncertain effects, the two retry budgets, generations and fencing;
- snapshots and restores;
- capacity observations with their source and age;
- operating policy with revisions;
- the protocol as a schema contract.

**Deferred.** The contracts leave room for these, and none is built until needed.

| Capability | Until |
| --- | --- |
| Delegations, enrollment and grants for agent operators | Stage 6 |
| Operators reaching other machines from a Linux machine | A requirement appears |
| Desktop environments and computer-use executors | A requirement appears. They would use the delegation broker |
| The process executor | A requirement appears |
| ACP adapters for Gemini, OpenCode and goose | Claude and Codex qualify |
| Event triggers and cases | Stage 6 |
| Preemption and parallel attempts | Evidence that one live attempt per job is limiting |
| A separate Unix user per Context | Routing proves insufficient |
| Mediated effects | A concrete operational requirement |
| Moving jobs and dependencies across machines | Rejected in D57 |

## Stages

Each stage ships a small, usable Mac surface with its backend.

1. **Scopes.** Templates, `halcyon scope new | list | check` and the registry, on the Mac only and with no daemon. Fixtures use temporary roots and two independent Contexts. Surface: the launcher lists scopes and opens a terminal in one. Built; see [D57](../../../deltas/HAL-DELTA-0036.md#stage-1--scope-tooling).
2. **Daemon.** Built on this Mac and for Linux, without the aggregator or the mirror; see [D57](../../../deltas/HAL-DELTA-0036.md#full-build-on-this-mac--2026-12-20). The Swift time box first. Then `halcyond` with the protocol contract, journal, principals, evidence store, snapshots and restores, status, and the Mac's aggregator and mirror. Installed on the Mac and one Linux machine with approval. Read-only. Surface: a Machines page in Settings.
3. **Sessions.** Built on this Mac, without the launcher action or the bar count. Replaces `rwork` for daily use. Includes:
   - the terminal executor and the tmux unit;
   - `halcyon open` and its short name, `hal`;
   - account homes and sign-in;
   - credential routing and the effective-account check;
   - session transcripts.

   Surface: the launcher opens a session in a scope on a machine, and the bar counts sessions waiting for input.
4. **Headless jobs.** Built on this Mac; the surface is the Settings Operations page. Includes:
   - runners with launch nonces, spools and adoption;
   - the Claude and Codex harnesses;
   - worktree, checkout and host environments;
   - the operating policy, approvals and escalations;
   - schedules and manual responsibilities;
   - bundles.

   Surface: an Ops window in Rooftops listing jobs, attempts and escalations.
5. **Capacity.** Built on this Mac, with a fixed estimate per attempt. Signals, staleness, admission with the reserve, and switching as linked attempts. Surface: limit states in the Ops window.
6. **Operators and events.** Delegations and grants built, from the CLI only. Event triggers and cases wait. Delegations, enrollment and grants, event triggers and cases. Surface: delegations in Settings.
7. **More executors.** ACP adapters. Desktop environments when a requirement appears.

## Targets and verification

**Offline checks** use no live desktop, network, real agent or credentials:
- unit tests for the state machines, admission, policy overrides, schedule fires and the scope check;
- a fixture agent that speaks stream-json, the Codex app-server protocol and ACP;
- protocol cases for truncation, gaps, duplicates, oversized frames, stale revisions and replayed idempotency keys;
- **recovery:**
  - every launch crash window;
  - adoption after the daemon is killed;
  - a killed runner;
  - a reopened journal;
  - a restore that raises the generation, and a fenced old copy;
- **attribution:** a call from inside an attempt is attributed to that attempt, even when it claims to be the owner;
- **the reconstruction fixture:**
  - a fake agent commits, writes outside its environment and crashes mid-turn;
  - a second attempt succeeds after a switch;
  - the check confirms the bundle answers all seven questions from records alone;
- two independent Contexts, with checks that nothing crosses between them.

**Isolated live trials,** with approval: a disposable scope on one Linux machine, a disposable tmux server, and one real account the owner chooses.

**Reconstruction trial.** The owner gives a fresh agent only the scope and a bundle from a real attempt, and judges its answers. A passing offline check is not acceptance.

**Proposed budgets:**
- `halcyond` uses under 30 MB of memory when idle.
- No polling. `halcyond` wakes only for due deadlines (schedule fires, backoff, expiries, resets) and for the 5 s heartbeat while a client is connected.
- After a reconnect, it catches up 10,000 journal events in under 2 s.
- An admission decision takes under 10 ms.

## Defaults the owner can change

| Default | Value |
| --- | --- |
| Push and merge policy in new scopes' `CONTRIBUTING.md` | None |
| Harness mode | The harness's own default |
| Approvals | The owner; wait 24 h, then deny |
| Credential routes | None beyond the agent account |
| Background reserve | Stop at 70% of a five-hour window and 80% of a weekly window, per Context |
| Work retries | 3, then escalate |
| Infrastructure retries | 5, backoff from 30 s to 30 min, then escalate |
| After uncertain effects | Retry in worktree and checkout; escalate on host |
| Schedule overlap | Skip |
| Switching | Automatic for headless jobs; the owner confirms in a terminal session |
| Transcript and patch retention | One year |
| Mac mirror | Everything, transcripts and patches included |

## Open

Deploying Halcyon builds to every enrolled machine is approved (owner, 2026-12-22). The [central history proposal](central-history.md) waits for the owner. Each stage after stage 1 needs its own approval.
