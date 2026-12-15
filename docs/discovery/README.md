# Halcyon · P0 owner review

**Discovery complete, decisions open.** December 14, 2026 on the owner's Mac. The subject is a personal desktop environment and machine control plane in one monorepo, with the owner and trusted agents as equal consumers. No production backend, permission, installation method or implementation milestone has been approved.

## The decision worth making now

**Start with a read-only explanation of the desktop.** A single on-demand Swift tool could answer “Which workspace is visible, which window belongs there, how fresh is that answer and what would prevent an action?” Show the owner plain text and give agents the same model as typed JSON and events. While it is running, turning it off must leave every existing shortcut and app working. This is [R1 in the proposed roadmap](P0-07-roadmap.md), not a program installed by this review.

Continue observing the already upgraded AeroSpace. Keep low-level remapping and mature apps. Own the policy, state, diagnostics, release plan and action contracts first. The largest avoidable risk is deciding to own every low-level mechanism before measuring which ones block a good experience.

| Finding | Why it changes the design |
| --- | --- |
| [The earlier upgrade](../runbooks/aerospace.md) matches the local Swift crash and the upstream focus fix. A restart still required eight moves and one layout correction | Keep 0.22.1-Beta as the comparison baseline. A restart and a successful recovery are different outcomes. Long-term stability remains open |
| [Real launcher scripts against a fake WM](evidence/glue.json) overrode a later workspace choice in 20/20 runs | Make human attention independent from placement. A newer selection cancels delayed focus even if the app launch succeeds |
| [Five read-only joins](P0-05-feasibility.md) matched 12/12 server and CG window identities, yet only five belonged to visible workspaces | Keep presence, workspace visibility, attention and geometry distinct. Reject stale targets |
| [Yazi trials](yazi-first.md) returned the wrong row in 3/3 cold no-dummy cases and an absent path in 3/3 default missing-file cases. Malformed tab input affected the active tab | Start with an idle single-tab session. Check same-tab load and hover, then confirm the actual file |
| [Live status reads](evidence/queries.json) had a 1.43 s maximum. [Process sample](evidence/process-sample.json) saw 261 bar-descendant PIDs in two minutes excluding lowercase WM clients | Measure a shared collector before attributing benefit to a new renderer. These are read timings and a sampled lower bound, not UI latency or a causal CPU result |
| [A real Accessibility client](probes/accessibility.swift) verified one hidden test control and declined two ambiguous matches in 3/3 runs | Prefer semantic actions with result checks. This proves a cooperative AppKit case only |
| [OmniWM and Rift](P0-03-upstream.md) already address difficult tree, display and identity problems | Qualify external options against the exact workflow before considering a fork. Neither was run |
| [Release check](release.md) found a matching AeroSpace archive digest, local code signature and an unnotarized distribution | A unified updater should check external prerequisites and distinguish supported artifacts from explicit exceptions |

## Read in order of interest

| Artifact | What it lets the owner decide |
| --- | --- |
| [P0-01 · Behavioral contract inventory](P0-01-behavior.md) | Preserve intentional behavior, review accidental coupling and identify dependencies for retirement |
| [P0-02 · Capability and sovereignty matrix](P0-02-sovereignty.md) | Compare 74 scoped capabilities, current and candidate responsibility, cost, risks, agent access and exit paths |
| [P0-03 · Upstream implementation audit](P0-03-upstream.md) | Compare 12 upstream projects by released source, development drift, API boundary and license |
| [P0-04 · Agent-native control architecture](P0-04-control.md) | Review identities, action semantics, grants, contention, automation and five end-to-end workflows |
| [P0-05 · Feasibility findings](P0-05-feasibility.md) | Distinguish measured behavior, earlier intervention, isolated experiments and untested transitions |
| [P0-06 · Architecture alternatives](P0-06-alternatives.md) | Compare native orchestration, derivative, independent WM and broader system ownership |
| [P0-07 · Proposed roadmap](P0-07-roadmap.md) | Decide the smallest useful build, stopping points, rollback, PWA retirement and qualification gates |
| [P0-08 · Owner decision register](P0-08-decisions.md) | Start with D01–D05. Defer decisions about control and deployment until needed |

**Technical companions** cover [platform APIs and limits](platform.md), [Yazi and Finder](yazi-first.md), [native shell and widgets](shell.md) and [distribution](release.md). The [decoded reference](evidence/reference.md) covers 178 tracked macOS entries, 712 manipulators, 83 transport emissions and 56 unique chords. The [upstream manifest](evidence/upstream.md) identifies exact trees. [The structured example](examples/reveal.json) and [probe instructions](probes/README.md) make the evidence inspectable.

## Evidence and scope

Source locations use dotfiles `9abd2be28bbf3d4cd13c1584ccbf20607945782a`. Local measurements apply to one Mac and the versions in P0-05. A successful static inspection does not establish runtime behavior. Inferences and proposals require separate qualification. Tests avoided changing live associations, competing WMs, permission requests, visible experiments and production control. The earlier stabilization is labeled separately.

The [original desktop draft](../../SPEC.md) and [phase packages](../phases/README.md) remain intact as a narrower baseline. P0 broadens discovery and proposes revisions. It does not amend the hashed draft, accept a gate or authorize production work. A later owner decision should record the reviewed revision and reconcile those drafts before implementation.

## Verify offline

From the repository root with the [existing development environment](../../README.md#check-the-draft), run the two checks below. The discovery check validates report coverage, table integrity, recorded aggregate consistency, pinned references and synthetic reveal cases. It never contacts a service or queries the desktop. It cannot establish that an upstream claim, software version or live measurement is still current.

```sh
.venv/bin/python docs/phases/P0.0/verify_bundle.py
.venv/bin/python docs/discovery/verify.py
```
