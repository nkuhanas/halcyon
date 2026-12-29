# The close chord quits Steam

- **Status:** applied
- **Owner decision:** 2026-12-28. The close chord did not close Steam. Asked whether it should quit Steam completely or only minimize the window, the owner answered: "it should destroy steam"
- **Authority:** the owner's answer
- **Base revision:** 1393476
- **What:** the close chord on a Steam window quits Steam. The check that forbids the WM from quitting apps now allows this one call
- **Why:** Steam draws its own frame in a helper, so macOS reports no close button. An earlier attempt pressed the app's Cmd+W menu command, which Steam does not have. That attempt is removed. Steam also refuses to be hidden and ignores its own `steam://close` addresses
- **Effects:**
  - The chord on any Steam window, Friends included, quits all of Steam. Downloads stop
  - It is an ordinary quit, so Steam can still ask first. Nothing is forced
  - It needs a clear answer that the window has no close button. A late or failed reply quits nothing
  - `preserveOnClose` can exclude Steam. The WM still quits no other app
- **Evidence:** an ordinary quit ended Steam and its helpers in 3.5 seconds. 2026-12-29: the owner tried the chord and answered "yes it closes steam"
- **Rollback:** revert this change and redeploy the WM
