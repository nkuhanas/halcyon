# Moonlight takes the empty workspace on the display it opened on

- **Status:** applied
- **Owner decision:** 2026-12-22. The owner reported: "opening moonlight and the WM missed it". The owner has not yet reviewed the result
- **Authority:** the owner for picking up the stream. Choosing the empty workspace shown on the display it opened on, and letting focus on the stream select its workspace, are an agent's choices
- **Base revision:** cd18545
- **What:**
  - A new stream binds to the selected workspace if it is empty and the stream opened on its display. Otherwise it binds to the empty workspace shown on a display it opened on. Before, an occupied selected workspace left the stream unmanaged, and window commands on it answered "Focus changed"
  - Focus on a managed stream shown on another display selects its workspace, as it already did for other windows. The stream fit then runs as before
- **Why:** with two displays, Moonlight reopened on the display that was not showing the selected workspace. That display's workspace was empty, but the old rule only looked at the selected one
- **Effects:** a stream that opens over occupied workspaces on every display it touches is still left unmanaged, and `login.latest.launches.stream` still reads `occupied`
- **Evidence:** the WM checks pass, including a new one: a stream on the other display takes its empty workspace, focus selects it, and the fit fills that display without moving the other window
- **Rollback:** revert this commit and reinstall the WM
