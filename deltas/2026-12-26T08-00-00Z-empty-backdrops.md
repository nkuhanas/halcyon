# Empty backdrops leave the display

- **Status:** applied
- **Owner decision:** 2026-12-25. The owner sent a window to a workspace on the other display "and the wm lost discord", then: "just work until its fixed". The owner has not reviewed this remedy
- **Authority:** the owner's direction to "just work until its fixed". The remedy is an agent's
- **Base revision:** 46b16e6
- **What:**
  - The WM moves one kind of window it does not manage: an empty, borderless, display-sized one that an app left behind. See [Empty backdrops](../docs/phases/WindowManager/README.md#empty-backdrops)
  - Status names each visible window that is on no workspace. A private trace beside the health record keeps the last 200 commands
- **Why:** the WM had the app's main window on the right workspace and had recorded no failure. The app also had an empty window over the whole display. In front, it would hide every tile there while the WM reported nothing wrong
- **Effects:**
  - **Privacy:** the trace holds window numbers, process ids, frames, fixed accessibility words and command names. No titles or content. It stays in the login's temporary folder
- **Evidence:** offline checks cover which windows qualify. That this window caused the report is inferred, not observed. The command had already left the short status history
- **Rollback:** revert this change and redeploy the WM
