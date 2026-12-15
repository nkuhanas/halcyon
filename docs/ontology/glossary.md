# Glossary

| Term | Meaning |
| --- | --- |
| Backend | The system reporting window state. AeroSpace is the initial backend. |
| Writer | Component allowed to issue a particular desktop mutation. |
| Epoch | Local lifetime of a backend connection. Reconnecting starts a new epoch even if the process ID is unchanged. |
| Sequence | Order assigned when an observation is requested or an event arrives, before asynchronous completion. |
| Snapshot | Coherent view of focus, visibility and occupancy at one revision. |
| Intent | Explicit user choice, including choosing the already-focused workspace. |
| Bank | Ordered set of ten user workspaces. |
| Rail | Per-display top bar showing a bank and system controls. |
| Visible | Displayed on a screen. At most one visible workspace is focused across the desktop. |
| Occupied | Contains at least one verified live window, regardless of focus. |
| Leaf | A window position in a binary split tree. |
| Solo | Temporary isolation of a leaf with recoverable siblings and their previous topology. |
| Shadow mode | Compute proposed changes and compare them to observed behavior without applying them. |
