# `hal` survives a lost connection

- **Status:** in progress
- **Owner decision:** 2026-12-29. "also hal explodes when connectivity drops, I'd prefer there be graceful handling"
- **Authority:** the owner's request. The times and the difference between machines are an agent's choice
- **Base revision:** f78baea
- **What:** `hal` notices a dead connection, says so, resets the terminal, and connects again to the same scope
- **Why:** SSH had no check of its own, so a dead connection only froze. When SSH ended, the other machine's terminal modes stayed on, so mouse movement was typed as text over the old screen
- **Effects:**
  - The two relays of a connection check on each other every 5 seconds. The owner's SSH command and settings are unchanged
  - After about 8 seconds of silence the last line says so. After 30 seconds, or 120 where connecting can want Touch ID, the connection ends
  - A machine with a key-only alias is tried again by itself. Any other waits for Enter, so no approval is asked for unexpectedly
  - A new connection returns to the scope the window showed, not always to the same tab
  - An outage longer than those times now ends a connection that SSH alone might have kept
- **Evidence:** offline checks on macOS and Linux. A trial over a real connection is pending
- **Rollback:** revert this change and reinstall `hal` on each machine
