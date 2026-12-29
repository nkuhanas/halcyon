# `hal` starts on the machines

- **Status:** applied
- **Owner decision:** 2026-12-28. "make hal start on the machine selector"
- **Authority:** the owner's request
- **Base revision:** 25ba96f
- **What:** `hal` opens with the cursor on the row of machines instead of this machine's scopes
- **Why:** the owner asked for it
- **Effects:**
  - Down or Enter goes to this machine's scopes, one key later than before
  - With a single machine, `hal` still starts on its scopes. `hal <scope>` still goes straight to that scope
  - A machine chosen from the row still opens on its scopes
- **Evidence:** offline checks
- **Rollback:** revert this change and reinstall `hal`
