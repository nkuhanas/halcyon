# Contributing to Halcyon

## Phase review

Start from the [phase register](docs/phases/README.md). A package records the specification, contract bundle, implementation report, delta register, verification evidence and gate decision. The owner can revise scope at any time. Record the actual reviewed revision and decision. Keep a reviewable baseline in Git.

For a change to an accepted contract, document the [delta](docs/deltas/TEMPLATE.md) and migration impact. Keep the schema, examples, code and traceability in sync. Use an [architecture decision](docs/decisions/TEMPLATE.md) to compare alternatives. An implementation fix that restores accepted behavior belongs in the implementation report.

## Verification

For an in-house replacement or a performance change, update the [replacement ledger](docs/performance/README.md). Preserve the old revision and workload, include CPU for helper processes where available, and report regressions and unavailable evidence alongside wins. Never infer whole-system energy from process counters. Keep raw activity, process identities and diagnostics local.

Run `tools/verify-wm.sh` for the [timed native WM](docs/phases/WindowManager/README.md). It only uses headless fixtures, a simulated incumbent and disposable peers. Check `python3 -B tests/wm_performance.py --require-targets` separately. Never invoke `prove` or `trial` as part of a build or verification. Both take over a real desktop. R1, the login bar and the shadow targets must remain independent from the writer.

Run `tools/verify-bar.sh` for the login bar, process controls and both palettes. The separate `tools/profile-bar.sh --live` samples an already-running session only. Never enable, roll back or stop an installed bar for a test.

For the [integrated offline desktop](docs/phases/Offline/README.md), use `tools/verify-offline.sh`. The headless suite includes deterministic replay, R1 regressions, binary separation checks, both sanitizers and historical checks. Use the existing schema interpreter for the two optional P0 checks. Only an explicit manual launch may enter the preview window. Generate visual evidence with `.build/release/halcyon-preview --render .build/preview`. Keep fixtures out of the observer and production CLI. Retain the [separate release measurements](docs/phases/Offline/performance.md) when changing critical paths.

Run the [R1 offline checks](README.md#check-r1-offline) and [historical validators](README.md#check-the-historical-bundles) from a clean environment. For a changed requirement, include a positive case and a failure case. Keep offline, live, observation-only and control tests distinct. Record the target build, test setup, results, cleanup and unresolved cases. Avoid full desktop installation for a source check. [R1-D01](docs/phases/R1/04-delta-register.md) requires passive reads. Do not run superseded live probes, add fallback inspection commands or silently drop the incomplete-coverage flag. Keep qualification-only effects outside the production link graph.

For the [R1 corrections](docs/phases/R1-review/qualification.md#reproduction), run the isolated worker regressions and both sanitizer variants separately from offline replay. Check the original and corrective aggregate packages independently. Preserve numerical failures and distinguish explicit capacity rejection from an admitted request with no outcome. Keep D24's [native WM direction](docs/deltas/HAL-DELTA-0003.md) separate from authorization to implement or activate further phases.

## Commits

Use `type(scope): imperative summary` for each verified change. Stage explicit paths, inspect `git diff --cached` and run `git diff --cached --check`. Never commit actual window inventories, keystrokes, titles, screenshots, credentials, generated caches or signing material.
