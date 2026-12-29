# One command for every check

- **Status:** applied
- **Owner decision:** 2026-12-29. "sure", to fixing the offline check and adding one command that runs every check
- **Authority:** the owner for both. How each check was repaired is an agent's choice
- **Base revision:** 5b999f3
- **What:** `tools/verify.sh` runs all offline checks and goes on after a failure. The offline and bar checks pass again
- **Why:** both had failed for reasons outside the code they check, so they could not show a real fault
- **Effects:**
  - The simulated agent moves another window, because a move now splits the next tile. The scenario still has a resize that overlaps a pending edit of an untouched window
  - The G0.T check compares documents that moved on since with the versions its commit sealed. No sealed hash changed
  - The P0.0 check accepts a link to a heading in the same document
  - Four bar panels have a second set of reference hashes for a Mac without a Retina display. They come from the code that recorded the first set, which draws the same pixels as today's. The first set is unchanged
- **Limits:** the four panels were not compared with the first set, because no Retina display was on. The sealed comparison needs the full Git history
- **Evidence:** a complete run of `tools/verify.sh`: all twelve suites passed in 22 minutes
- **Rollback:** revert this change. Nothing is installed
