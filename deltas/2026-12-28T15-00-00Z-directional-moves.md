# Move a window into the tile it heads for

- **Status:** applied
- **Owner decision:** 2026-12-28: "the behavior is not exactly hyprland … if I try to move a window from left to right, it just swaps it with that window, instead of engaging a dwindle from where im trying to move it to (right or top right if im using the up movement after)"
- **Authority:** the owner for the behaviour. Trading places inside one split, and when the tile is too small, is an agent's choice
- **Base revision:** 9172792
- **What:** a directional move takes the window out of its place, which closes, and splits the tile next to it in that direction. The longer side is split. The window stays level with its old place, or enters at the near edge
- **Why:** a move only swapped two windows, so the shape of a workspace could not be changed with the keys
- **Effects:** the rest of the workspace is laid out again after a move, and a window entering a new tile takes half of it. The two halves of one split still trade places and keep their ratio
- **Evidence:** [move checks](../tests/planner/Moves.swift), random transitions in the planner checks, and `tools/verify-wm.sh`
- **Rollback:** revert this commit and run `tools/apps.sh update wm`
