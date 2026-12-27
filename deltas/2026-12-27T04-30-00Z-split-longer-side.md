# Splits without a pointer follow the tile's shape

- **Status:** applied
- **Owner decision:** 2026-12-26. The owner reported that windows sent from workspace 4 to 12 on another display were tiled "like accordion but also just not correct". The owner has not reviewed this remedy
- **Authority:** the owner's report. The remedy is an agent's
- **Base revision:** caba7eb
- **What:**
  - **Before:** with the pointer on another display, every new window took the right half of its neighbour, however narrow that was
  - **After:** it takes the right half of a wide tile or the bottom half of a tall one, the rule the pointer already followed. A floating window with no earlier tile to return to does the same
- **Why:** five sends made tiles of 1/2, 1/4, 1/8, 1/16 and 1/16 of the width
- **Effects:** new windows only. An existing layout keeps its splits
- **Evidence:** [repeated sends](../tests/wm/SendFollow.swift) and [splits](../tests/planner/Splits.swift)
- **Rollback:** revert this commit and run `tools/apps.sh update wm`
