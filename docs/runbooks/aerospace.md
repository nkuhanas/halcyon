# AeroSpace stabilization · 2026-12-14

**R1 update · 2026-12-15 UTC.** Keep this incident record as historical evidence. The server can lay out windows and synchronize focus after inspection commands. The owner [requires passive production reads](../phases/R1/04-delta-register.md). Use [the current observer](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/README.md#use-the-observer) for a bounded health check. The old procedure and manual recovery below are outside R1 authority.

## Incident

Three local reports on December 9, 13 and 14 showed the same Swift assertion in AeroSpace 0.21.3-Beta. The December 14 runtime log recorded `MacWindow is already unbound` at `TreeNode.swift:122` during a socket `focus --window-id` request. The path through `makeFloatingWindowsSeenAsTiling` matches [issue 1311](https://github.com/nikitabobko/AeroSpace/issues/1311). The reports do not establish which helper submitted the requests.

[0.22.0-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.0-Beta) includes the focus fix and changes how `join-with` handles a neighboring container. [0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) includes a further crash hotfix.

## Applied change

On macOS 26.6.2 with two displays and dotfiles revision `9abd2be`, the installed cask and running server were both 0.21.3-Beta. The upgrade used only `nikitabobko/tap/aerospace`. The new archive SHA-256 matched the Homebrew declaration. The designated code signing requirement matched the old app. After a normal app restart the CLI and server reported 0.22.1-Beta at `381b3e2`.

The restart redistributed windows. Eight needed explicit workspace moves, and one workspace root needed its horizontal tiling restored. After recovery and again after the trial, the 10 (window ID, PID, workspace, parent layout, fullscreen) rows matched the pre-restart set. Both displays, workspace visibility and focused window matched. This does not certify every background frame or arbitrary nested trees.

## Historical recheck

The earlier trial used these commands from the dotfiles checkout. Do not run this sequence on the active desktop. The original instructions are preserved at [the reviewed revision](https://github.com/nkuhanas/halcyon/blob/867219ae02eb2870ac1f65c76fb5cb45ab0dad0c/docs/runbooks/aerospace.md).

```text
aerospace --version
aerospace reload-config --no-gui --dry-run --warnings-as-errors
aerospace list-monitors
aerospace list-workspaces --monitor all --format '%{workspace} %{monitor-id} %{workspace-is-visible} %{workspace-is-focused}'
aerospace list-windows --all --format '%{workspace} %{window-id} %{app-pid} %{window-parent-container-layout} %{window-is-fullscreen}'
python3 macos/scripts/reconcile-dead-windows.py --check
ruby macos/aerospace/generate-monitors.rb --check
ruby macos/tests/test_monitor_assignments.rb
ruby macos/scripts/validate-transport-bindings.rb macos/karabiner/karabiner.json macos/aerospace/aerospace.toml
(cd macos/tests && python3 -m unittest test_dead_windows test_focus_recovery test_workspace_focus_events test_workspace_rails test_minecraft_workspaces)
```

Keep output local. An optional live check requires an empty workspace and disposable windows. Record focus first, open three resizable windows one at a time, verify a local split, float one and issue overlapping focus requests against only those windows. Check the server PID. Close the fixtures and verify the original assignments, focus and rail. Never replay old window IDs.

## Results and limits

- Strict dry run, monitor generator, keyboard generator check, 56 transport chords, 3 Ruby tests and 38 focused Python tests passed.
- The disposable trial preserved the left 756 × 949 leaf and split the right into two 756 × 475 leaves. Twelve focus calls in four batches of three with a floating window completed under the same server PID. No remaining test windows were present at final comparison.
- Twenty successful timed subprocess queries per operation through `macos/scripts/aerospace-client.sh` gave median / nearest-rank p95 of 89.8 / 133.5 ms for focused workspace and 85.8 / 90.7 ms for all workspace/window ID pairs. These include client startup and IPC. They do not measure key-to-paint latency.
- Full macOS discovery ran 127 tests and reported four errors in `test_resident_retry` involving a missing `aliases` key. SSH behavior was outside this change.
- Repeat after sustained use, docking changes, deeper container joins and sleep/wake. A short success does not establish a long-term crash rate.

## Recovery

Before another upgrade retain the prior archive, matching cask declaration, config and a fresh private inventory of desktop state. Preserve the managed config link. If the backend regresses, stop the failing instance, restore the verified prior release through Homebrew, start one instance and check client/server parity. Restoring 0.21.3 reintroduces the known race. Reconcile only current identities confirmed by both owner process and window, and honor any newer user navigation. Avoid automatic reflow and application termination.
