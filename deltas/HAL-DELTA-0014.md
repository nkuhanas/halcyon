# HAL-DELTA-0014 · D35 · One owner after a cutover

- **Status:** applied

**Owner decision · 2026-12-16 Pacific**

Starting point `73132e8f29457597327f712ec0f1110864ed4487`. The owner wants in-house replacements to take over completely and be patched in place. This supersedes the automatic and manual vendor return provisions of [D31](HAL-DELTA-0010.md) and [D32](HAL-DELTA-0011.md). Preserve those historical tests, [D24](HAL-DELTA-0003.md), [D33](HAL-DELTA-0012.md), [D34](HAL-DELTA-0013.md) and the passive R1 grant.

- A completed cutover has one active implementation and one login selection. Never run a predecessor in reserve, relaunch it after a failure, or require it to apply a fix. Remove obsolete switches, clients and reconnect loops. Apply this principle to future approved replacements. It grants no new desktop or removal permissions.
- Recoverable failures belong to their operation. Missing close evidence cannot authorize another press, a claim of removal, or shutdown. Temporarily fence unsafe work. If a worker loses authority or cannot explain a write, discard the old grant and pending commands. Reacquire within Halcyon using fresh observations. Keep ownership exclusive through cleanup.
- Only a genuine crash should require manual relaunch. Explicit quit, logout and supervised replacement remain intentional stops. Launch once per login. No automatic activation of another manager or automatic launchd respawn on crash.
- The owner can open **Halcyon WM** or run `tools/wm.sh relaunch`. `tools/wm.sh update` stages and verifies a signed patch before handing off to the updated native build. Never start a second writer. Preserve private user settings and installed vendor data.
- Keep historical costs and failures. Record the current implementation, all remaining processes, and comparable before/after evidence for each migration. A process disappearing proves that its cost is no longer incurred. A faster user interaction needs its own measurement.

[Operations](../docs/phases/WindowManager/README.md) · [Qualification](../tools/verify-wm.sh) · [Incident](../docs/performance/wm/resident/README.md) · [Replacement costs](../docs/performance/wm/cutover/README.md)
