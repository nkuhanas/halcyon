# Send a pasted image over the connection already open

- **Status:** applied
- **Owner decision:** 2026-12-28: "yes", to sending images over the connection already approved, so that an image needs no Touch ID of its own
- **Authority:** the owner for the change. The format is an agent's choice
- **Base revision:** 9ffcdf8
- **What:** [Pasted images](../docs/phases/Agents/README.md)
  - **Before:** each image opened a second SSH connection, which asked for Touch ID where the machine requires it
  - **After:** the image travels among the keys of the open connection. `halcyon relay` on the other machine takes it out and pastes its path. The `halcyon paste` command is gone
- **Why:** an approval for each image, within 20 seconds, was easy to miss
- **Effects:**
  - **Security:** SSH settings and the approval to connect are unchanged. The other machine still cannot ask for the clipboard
  - **Compatibility:** `hal` on the Mac opens only machines with this version, so install it there first. A `hal` opened before needs to be opened again to paste images
- **Evidence:** the [operations checks](../tests/operations/main.swift) pass on macOS and Linux. They cover an image sent through a terminal to an agent's tab, a shell's tab, a refused file, and frames cut into pieces
- **Rollback:** revert this commit, then run `tools/linux.sh install <host>` and `tools/operations.sh install`
