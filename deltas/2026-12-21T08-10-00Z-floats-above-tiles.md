# Floats stay above tiles, with two private calls

- **Status:** applied
- **Owner decision:** 2026-12-20. The report: "the WM isnt following the semantic of floating always on top". Asked to run a short live test and, if it passes, add two private macOS calls for focusing tiles and putting floats back on top: "yes go fix"
- **Authority:** the owner for the two calls and that purpose. The 0.3 second wait and the retry limits are proposals the owner hasn't reviewed
- **Base revision:** f7168ce91a73932a56f59fe78527643845d2dba8
- **What:** a narrow exception to [D34](HAL-DELTA-0013.md), which allowed no private WindowServer calls. `_SLPSSetFrontProcessWithOptions` and `SLPSPostEventRecordTo` are resolved at run time in [one file](../apps/wm-session/QuietFocus.swift). Only a workspace with a float uses them. [D48](HAL-DELTA-0027.md) still governs Halcyon's own windows
- **Why:** giving a tile the keyboard raised it over the float. A raise request to another app reports success and does nothing. All six repairs on 2026-12-20 failed, as did 20 of 20 in D48's bench
- **Effects:**
  - **Focus:** hover and keyboard focus no longer raise a tile beneath a float
  - **Clicks:** the float's app is in front for a moment while a covered float is put back. The WM never does this within 0.3 seconds of a click or a key
  - **Input:** the WM reads how long ago the last click or key was. It gets a time, never a key
  - **Protections:** System Integrity Protection stays on. No new permission. Posting needs the Accessibility access the WM already has
  - **Risk:** a macOS update can change or remove the calls. A missing call or a focus that doesn't read back means the ordinary raise
- **Evidence:** in throwaway windows on macOS 26.6.2, a tile became active below the float, and a covered float went back above in 9 of 9 repairs. On 2026-12-21 the owner ran `tools/check-float-order.sh --check-focus` on their Mac and it passed: the tile had the keyboard within 10 ms each time, a covered float went back in 5 to 26 ms, and the float stayed above, also within one app. [Order fixtures](../tests/wm/Floating.swift) cover the wait, both float orders, refusal, restless apps and misses
- **Rollback:** revert this commit and run `tools/apps.sh update wm`
