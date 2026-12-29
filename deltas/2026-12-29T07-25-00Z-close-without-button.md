# Close a window that has no close button

- **Status:** in progress
- **Owner decision:** 2026-12-28. The owner reported that the close chord does not close Steam. The owner has not reviewed this remedy
- **Authority:** the owner's report. The remedy is an agent's
- **Base revision:** efcb744
- **What:** when a window has no close button, the close chord presses its app's own Cmd+W menu command. If the app has that command switched off, the trace says so and nothing is pressed
- **Why:** Steam draws its own frame, so macOS reports no close button and the WM withheld every press
- **Effects:**
  - Windows with a close button are closed as before
  - The WM still never quits an app. Steam keeps running after its window closes
- **Evidence:** pending the owner's trial on Steam
- **Rollback:** revert this change and redeploy the WM
