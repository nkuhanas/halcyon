# Chords work in password fields

- **Status:** in progress
- **Owner decision:** 2026-12-29. "Regarding any textbox, it messes up all my chords. This goes for firefox, keepass, strongbox, literally anything with a textbox, chords like alt+1 just type 1 into the textbox instead of nav'ing me"
- **Authority:** the owner's request. The route is an agent's choice
- **Base revision:** acb7dcb
- **What:** while macOS hides key presses, Input registers the active map's action chords with macOS as system shortcuts
- **Why:** macOS hides keys from every filter while a password field is active. Input stepped aside there, so chords went to the field
- **Effects:**
  - Chords that use Command, Option or Control, as the keyboard sends them, do their action in a password field
  - The chords come from running the active map for the keyboard used last, because two keyboards can send one chord for different actions
  - Input learns only that one of these chords was pressed. It still sees nothing that is typed
  - Caps and Globe chords still type their plain key there, because macOS does not treat those keys as modifiers. Rules that pass on or translate a key, such as Ctrl+V as paste, do not apply there
  - Input checks five times a second whether keys are hidden, because macOS sends no notice
  - `tools/apps.sh keyboard status` says when keys are hidden, how many chords are registered and how many were used
- **Limits:** the owner named every text box. Ordinary text boxes do not hide keys, and no failure in one was seen in four minutes of watching. If chords still fail there, this is not the cause
- **Evidence:** offline checks. A press in a real password field is pending the owner's trial
- **Rollback:** revert this change and update Input
