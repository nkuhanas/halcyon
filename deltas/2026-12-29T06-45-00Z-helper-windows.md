# Take windows an app draws from its own helper

- **Status:** applied
- **Owner decision:** 2026-12-28. The owner reported that Steam "doesnt tile at all and the wm never takes it". The owner has not reviewed this remedy
- **Authority:** the owner's report. The remedy is an agent's
- **Base revision:** 94c8ebe
- **What:**
  - The WM takes a window from an accessory process when its bundle ID extends that of a running regular app
  - Such a window must also be the process's main window, which should keep the helper's menus out
- **Why:** Steam draws its windows in `Steam Helper`, which macOS lists as an accessory. The WM took windows from regular apps only. Its own trace called Steam's window `ordinary`, so nothing else stood in the way
- **Effects:**
  - Menu bar apps and system agents are still left alone
  - Steam's Friends window tiles too
  - Steam offers no close button, so the close chord is withheld there
- **Evidence:** offline checks cover the bundle ID rule. With the installed WM `8d3de1dfc868`, Steam's main and Friends windows took tiles on one workspace and nothing visible was left without one. Opening Steam puts the helper in front, so focus, outline and moves needed no change. Two Steam menus seen in the trace were fixed-size `AXDialog` windows, which the WM already refuses. A Steam game and a cold start of Steam were not tried
- **Rollback:** revert this change and redeploy the WM
