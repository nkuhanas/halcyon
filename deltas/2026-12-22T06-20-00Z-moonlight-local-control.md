# Moonlight takes window commands under local control

- **Status:** applied
- **Owner decision:** 2026-12-21. With Moonlight on local control the owner reported: "I cant send its window anywhere and in general its consuming all my inputs without doing anything" and "nor does it get highlighted like my active window should". The owner has not yet reviewed the result
- **Authority:** the owner for window commands and the outline on the stream. Refusing a send into an occupied workspace, showing the outline in remote control too, and leaving hover unchanged are an agent's choices
- **Base revision:** a77cee7
- **What:**
  - With Moonlight in front, the WM accepts every command, not only workspace selection. Send, float, close and the rest act on the stream window. Before, they were refused and Input counted them as refused
  - Sending the stream to an occupied workspace is refused, as sending another window into the stream's workspace already was
  - The focused stream gets the focus outline. Before, the outline was cleared whenever Moonlight was in front
- **Why:** in remote control Input forwards every key to Moonlight, so a WM command that arrives with the stream in front was chosen under local control. The old rule treated Moonlight in front as remote control
- **Effects:** the outline also shows under remote control, since the WM does not know the mode. Hover still cannot take focus from the stream, so moving the pointer across its edge during remote control keeps the keys with the host. Keys that no rule claims stay blocked under local control by the owner's private map
- **Evidence:** the WM checks pass with the command guard now allowing everything but a locked session, and the source guard keeps the outline read behind the focus gate
- **Rollback:** revert this commit and reinstall the WM
- **Correction, 2026-12-24:** closing did not work. The guard accepted the command, but the close step still refused every stream window, so the WM reported `Close withheld`. The owner reported it, and that refusal is removed. The checks do not press a real close button
