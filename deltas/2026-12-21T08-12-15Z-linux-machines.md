# Run Halcyon on a Linux machine, and reach it with `hal`

- **Status:** applied
- **Owner decision:** 2026-12-21. "we have other machines now through tailscale. Right now, priority is moreso on [one server]. So that would need a scope for the machine itself", with two existing projects there "retrofitted into proper scopes to work with hal". The owner added: "this is essentially the first also remote machine dogfooding". This approves installing on that machine and ends "Linux builds wait" in [D57](HAL-DELTA-0036.md). It approves no other machine
- **Authority:** the owner
- **Base revision:** 2bc9cce267e15a3adf97bb74d640a67c4d0ca748
- **What:**
  - `halcyon` and `halcyond` build for Linux on x86_64, from the same sources as the Mac. What differs is in `packages/operations/Platform.swift`, `integrations/process/Launch.swift` and `apps/halcyond/System.swift`.
  - `tools/linux.sh` builds and checks them in a container on the Mac, and installs them in the owner's home on one machine, as systemd user services.
  - `machine.json` gains `ssh`, the owner's own SSH command, and `machines`, the SSH hosts that run Halcyon too. `hal` lists those machines after the scopes, and `hal <machine> [<scope>]` goes straight there. The machine's own `hal` takes over, so its tabs live there and outlast the connection. SSH tabs use the same command.
- **Why:** agents on a server must keep working while the Mac is away, which a session held by the Mac cannot do
- **Effects:**
  - **Mac:** halcyond and the CLI now start programs through one small launcher on both platforms. On Linux, Foundation's `Process` also waits for whatever a command leaves running, so a tmux server would have hung the daemon.
  - **Design changes:** a glibc build with Swift's libraries inside replaces the musl one. It needs glibc 2.36 or later, so Debian 12 or later. Jobs start as detached processes that a daemon restart leaves alone, not as transient systemd units.
  - **Event log:** on Linux, the daemon's events go to systemd's journal.
  - **Protocol:** unchanged
- **Evidence:** `halcyon-scope-check` and `halcyon-operations-check` pass on Linux and on the Mac. They drive the real daemon with fixture agents: jobs, approvals, crashes, restarts, tabs, snapshots and restores. The install was rehearsed on a clean Debian 13 container, where tabs outlasted a cut connection and a daemon restart. The same day it was installed on the owner's Debian 13 server: its three scopes list, and Codex opens in two of them, signed in as the owner. Not yet seen: `hal <machine>` over the owner's real connection, and a Codex job on Linux
- **Rollback:** on the machine, disable `halcyond` and `halcyon-tmux` with `systemctl --user disable --now`, then delete `~/.local/lib/halcyon` and its three links in `~/.local/bin`. On the Mac, remove `machines` from `machine.json`
- **Open:** aarch64 builds, the Mac's combined view and mirror of other machines, and jobs submitted from the Mac to another machine
