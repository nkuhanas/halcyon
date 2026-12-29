# Contributing to Halcyon

## Phase review

Start from the [phase register](docs/phases/README.md). A package records the specification, contract bundle, implementation report, delta register, verification evidence and gate decision. The owner can revise scope at any time. Record the actual reviewed revision and decision. Keep a reviewable baseline in Git.

For a change to an accepted contract, document the [delta](deltas/TEMPLATE.md) and migration impact. Name a new delta `YYYY-MM-DDTHH-MM-SSZ-slug.md` in UTC and list it in the [register](deltas/README.md). The numbered `HAL-DELTA-NNNN` deltas are history. Keep the schema, examples, code and traceability in sync. Use an [architecture decision](docs/decisions/TEMPLATE.md) to compare alternatives. An implementation fix that restores accepted behavior belongs in the implementation report.

## Verification

Run `tools/verify.sh` for every offline check at once. It takes 20 to 25 minutes, goes on after a failure, and names the output of each failed check. The scripts below run one part.

For an in-house replacement or a performance change, update the [replacement ledger](docs/performance/README.md). Preserve the old revision and workload, include CPU for helper processes where available, and report regressions and unavailable evidence alongside wins. Never infer whole-system energy from process counters. Keep raw activity, process identities and diagnostics local.

For [Power, Clipboard and System](docs/phases/Services/README.md), run `tools/verify-services.sh`, the bar, input and WM suites, and `tools/verify-offline.sh`. The default checks use a unique pasteboard, local socket pairs and injected policy drivers. Never exercise a real file chooser, change sleep policy, restore a VPN, send a restart event or grant clipboard access in a headless check.

For [Files and Yazi](docs/phases/Files/README.md), use `tools/verify-files.sh` for fixtures, the signed release boundary, sanitizers and the archived measurements. Run the Input, Capture, WM and bar suites for changes to their surfaces. The separate scratch flags start real Yazi processes. Never target an existing tab in a test. Treat menu delivery, a saved preference, actual folder resolution and verified hover as separate results.

For [Media](docs/phases/Media/README.md), run `tools/verify-media.sh`, and `tools/verify-capture.sh` for the files it shares with Capture. Both use synthetic private media.

For [Input and Settings](profiles/README.md#keyboard), run `tools/verify-input.sh` independently in a clean checkout. It builds its own products and checks the portable profile pair, synthetic positions and devices, offscreen editor, wheel, release, profile, admission, helper recovery and sanitizers. Run `tools/verify-wm.sh` for command handling. `python3 -B tests/input_cost.py` and `python3 -B tests/keyboard_cost.py` check the recorded comparisons. Real input, hardware inspection, one-way private import and login enrollment stay outside headless verification. Keep keyboard events, editable maps and personal selectors out of diagnostics and Git.

For the [native WM](docs/phases/WindowManager/README.md) and [profile](profiles/README.md), run `tools/verify-wm.sh`. For cursor, reflow and stream evidence run `python3 -B tests/navigation_cost.py`. For cross-display moves, arrivals and their desktop costs run `python3 -B tests/arrivals_cost.py`. Run `python3 -B tests/wm_performance.py --require-targets` and `python3 -B tests/wm_cutover.py --require-targets` separately. Keep the historical importer isolated. R1, the bar and shadow targets must remain independent from the writer. A clean checkout needs no personal files.

For [focus decoration](docs/phases/WindowManager/README.md#focus-outline), run `tools/verify-ui.sh`, the WM, bar and Capture suites, and `python3 -B tests/outline_cost.py`. Use `tools/profile-outline.sh --draw` for fresh detached paint measurements. The separate `--check-order` probe needs an explicit interactive Mac session. It creates temporary out-of-view windows and never accepts an owner window target. Keep it out of the headless suites.

Run `tools/verify-bar.sh` for the login bar, process controls and all three palettes. Check [Rooftops](docs/design/rooftops/README.md#verification) when changing artwork or controls. The separate `tools/profile-bar.sh --live` samples an already-running session only. Never enable, roll back or stop an installed bar for a test.

For the [integrated offline desktop](docs/phases/Offline/README.md), use `tools/verify-offline.sh`. The headless suite includes the package graph and source guards, deterministic replay, binary separation checks, both sanitizers and historical archive checks. Use the existing schema interpreter for the two optional P0 checks. Only an explicit manual launch may enter the preview window. Generate visual evidence with `.build/release/halcyon-preview --render .build/preview`. Keep fixtures out of production apps. Retain the [separate release measurements](docs/phases/Offline/performance.md) when changing critical paths.

Run the offline suite and [historical validators](README.md#check-the-historical-bundles) from a clean environment. For a changed requirement, include a positive case and a failure case. Keep offline, live, observation-only and control tests distinct. Record the target build, test setup, results, cleanup and unresolved cases. Avoid full desktop installation for a source check. Do not run superseded live probes. Keep qualification-only effects outside the production link graph.

Keep each cutover complete. Once Halcyon owns a domain, remove the predecessor's detection, import, rollback and comparison paths in the same delta. Historical records may link the last revision that contained them.

## Commits

Use `type(scope): imperative summary` for each verified change. Stage explicit paths, inspect `git diff --cached` and run `git diff --cached --check`. Never commit actual window inventories, keystrokes, titles, screenshots, credentials, generated caches or signing material.
