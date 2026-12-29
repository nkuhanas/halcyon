# Paste a copied image file into another machine's tabs

- **Status:** applied
- **Owner decision:** 2026-12-28: "still isnt working for me", about pasting images into another machine's tab
- **Authority:** the owner for the feature. The rule for files is an agent's choice
- **Base revision:** af13434
- **What:** [Pasted images](../docs/phases/Agents/README.md)
  - **Before:** a copied image file was passed over, because a copied file also offers its name or path as text. Nothing said so
  - **After:** `Ctrl+V` sends one copied image file as PNG. `logs/paste.log` also says when the clipboard held no single image
- **Why:** Halcyon Files and Finder copy a screenshot as a file
- **Effects:**
  - **Privacy:** `hal` reads the one file the owner copied, when the owner presses the key
  - **Compatibility:** only the Mac's `hal` changes. Text alone, other files and several files paste as before
- **Evidence:** the [operations checks](../tests/operations/main.swift) cover an image file with its path as text, other formats, plain text, another file and several files
- **Rollback:** revert this commit, then run `tools/operations.sh install`
