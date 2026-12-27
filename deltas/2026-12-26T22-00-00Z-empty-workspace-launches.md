# Every launch chord works on an empty workspace

- **Status:** applied
- **Owner decision:** 2026-12-26. The owner reported that browser launch chords "just often" fail on empty workspaces, and sometimes the file and terminal chords. The owner has not reviewed this remedy
- **Authority:** the owner's report. The remedy is an agent's
- **Base revision:** acf1c1b
- **What:**
  - Every app launch chord follows the rule that only the terminal, file and `hal` chords had. It opens on the selected workspace unless another app comes forward after the key
  - The previous app no longer blocks a launch by staying in front, whether it is parked, on the other display, or the Finder
  - The WM checks that its empty-workspace key receiver came forward, and asks again through Accessibility if not
- **Why:** the trace shows the browser chord refused 18 of 19 times on an empty workspace. In all 16 visits it recorded, the receiver had not come forward by the next command, so the parked app still had the keyboard
- **Effects:**
  - **Privacy:** the trace also records the workspace number, time and result of each receiver request
- **Evidence:** offline checks cover all five app chords on one and two displays
- **Rollback:** revert this change and redeploy the WM
