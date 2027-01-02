# Take a window that opens in the parking corner

- **Status:** applied
- **Owner decision:** 2027-01-01. The owner reported that "roblox studio isnt tiling at all". The owner has not reviewed this remedy
- **Authority:** the owner's report, and the standing permission to deploy. The remedy is an agent's
- **Base revision:** be04c8a
- **What:**
  - The WM takes a new window even if it opens in the corner where hidden workspaces are parked
  - `tools/wm.sh status` names such a window if it still gets no workspace
- **Why:** Roblox Studio saves its window position when it quits and restores it at launch. It had saved the parking corner, so it opened there with one pixel showing. The WM skipped every new window in that corner, in the status too
- **Effects:**
  - Windows with a saved workspace are unaffected. A separate check keeps them out of discovery until they return to it
  - A window already stuck in the corner gets a tile when its app next comes to the front
- **Evidence:** offline checks place a window that opens in the corner, in eight combinations of process, size and workspace. The step that finds new windows needs a live desktop, so the owner's next use of Studio is its test
- **Rollback:** revert this change and redeploy the WM
