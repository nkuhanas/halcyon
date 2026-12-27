# HAL-DELTA-0022 · D43 · Resolve ambiguous windows during reattachment only

- **Status:** applied

**Owner authorization · 2026-12-16 Pacific**

At `c2c34a0ec4e38944d83b0dd263171444b993420e`, two parked windows of one application had exactly the same frame. A refresh retained six of eight homes. Public Accessibility enumeration and position queries did not identify which handle matched each WindowServer number. The owner authorized the read-only private lookup only for this restart ambiguity. This is a narrow production exception to [D14](../docs/phases/G0.T/disposition.md). All other private API use retains its previous boundary.

[Reattachment](../apps/wm-session/Reattachment.swift) runs only after an ambiguous public join during [restore](../apps/wm-session/NativeLedger.swift). Require checkpointed aliases, a current process and birth, an exact old frame and a complete group of at least two. Resolve the optional symbol at runtime. Require a unique bijection twice, matching WindowServer rows and the same elements across enumerations even if order changes. The common 850 ms budget still applies. Discovery, focus, placement and hover have no access to this lookup.

A missing symbol, error, timeout, changed lifetime, extra candidate or disagreement leaves the unresolved group alone. A subsequent checkpoint may omit unmatched homes. There is no supported stability guarantee across macOS upgrades. Remove this fallback if public evidence becomes sufficient or on a compatibility failure. Keep the public join and [negative tests](../tests/wm/WindowJoin.swift).

The owner separately assigned the affected pair to workspace 1. During the one-time repair the writer was stopped under the installation lock. Both private session locks, a fresh identity check and a dry plan protected the checkpoint change. The signed build at `26067be5c57e1cbf72eecf5ff90eb79036db160d` rejoined four surviving homes and the two restored ones with no unmatched window at that check. This assignment created no permanent application route. No app was closed or reloaded for the repair.
