# Contributing to Halcyon

## Phase review

Start from the [phase register](docs/phases/README.md). A package records the specification, contract bundle, implementation report, delta register, verification evidence and gate decision. The owner can revise scope at any time. Record the actual reviewed revision and decision. Keep a reviewable baseline in Git.

For a change to an accepted contract, document the [delta](docs/deltas/TEMPLATE.md) and migration impact. Keep the schema, examples, code and traceability in sync. Use an [architecture decision](docs/decisions/TEMPLATE.md) to compare alternatives. An implementation fix that restores accepted behavior belongs in the implementation report.

## Verification

Run the [offline checks](README.md#check-the-draft) from a clean environment. For a changed requirement, include a positive case and a failure case. Keep offline, live, observation-only and control tests distinct. Record the target build, test setup, results, cleanup and unresolved cases. Avoid full desktop installation for a source check.

## Commits

Use `type(scope): imperative summary` for each verified change. Stage explicit paths, inspect `git diff --cached` and run `git diff --cached --check`. Never commit actual window inventories, keystrokes, titles, screenshots, credentials, generated caches or signing material.
