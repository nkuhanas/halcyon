# Give the relayed program its terminal, so new sizes arrive

- **Status:** applied
- **Owner decision:** 2026-12-28. The owner reported that `hal` windows with Claude Code or Codex "explode when they get tiled", with screenshots of agents drawn at half height. The owner has not reviewed this remedy
- **Authority:** the owner's report. The remedy is an agent's
- **Base revision:** efcb744
- **What:** the relayed program opens its terminal itself, after its session starts
- **Why:** the relay opened the terminal while starting the program. On macOS that leaves the program without a controlling terminal, so SSH never heard that the window had a new size, and the other machine kept drawing for the old one. The relay caused this when it arrived for pasted images
- **Effects:**
  - A `hal` window to another machine follows every resize. Windows already open keep the fault until reopened
  - SSH ends when its window closes
  - SSH can ask for a passphrase or a host key in the window again, and Ctrl+C reaches it while it connects
- **Evidence:** for one affected window the terminal had 80 rows at SSH and 39 on the other machine. Telling the running SSH about its size repaired it, and the owner confirmed. A new offline check fails on the old code and passes on this one. The check runs a program that is not a shell, because a shell takes the terminal for itself and hides the fault. With the installed `hal` (`13934763625d`), another machine's home screen filled the terminal after each of four resizes
- **Rollback:** revert this change and reinstall `hal`
