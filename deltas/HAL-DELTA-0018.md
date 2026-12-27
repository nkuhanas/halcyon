# HAL-DELTA-0018 · D39 · Suite activity

- **Status:** applied

**Owner direction · 2026-12-16 Pacific**

Starting point `2935c314f688e9407078ba2d2089224ca633cc47`. Extend the local redacted diagnostics requirement in §7 of the master specification and D04 to support triage across Halcyon applications. Include significant alerts, errors and evidence of crashes. The owner authorized refreshing the bar and WM after checks, preserving workspaces.

[Activity](../packages/activity/Activity.swift) landed at `073bd3ecf303cfc64e2d04f25b261ae2f3adc0f6`. The engineering choice is a bounded local SQLite journal with a closed vocabulary, a foreground query tool and optional inspection of matching macOS diagnostic report headers. The WM guardian and bar supervisor already have useful outcome evidence. They report changes without adding synchronous work to keyboard handling. The graphical preview and shadow entrypoints and the on-demand Capture app opt in on actual launch. Passive CLI, media inspection and test-only utilities retain their separate boundaries.

A private journal and diagnostics CLI provide evidence, never operational authority. Storage denial cannot block WM operation. Discontinuities are explicit. SIGKILL, machine loss and the absence of a matching report can leave gaps. No promise of detecting every crash. No raw titles, paths, input, media, machine identifiers or error strings enter the journal.

[Usage and retention](../docs/phases/SuiteUI/README.md#investigate-a-problem) · [Private fault and concurrency checks](../tools/verify-activity.sh). Rebuild or repair affected apps through the suite workflow. Do not clear history as a repair or alter the desktop writer.
