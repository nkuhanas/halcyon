# HAL-DELTA-0021 · D42 · Workspace selection and cursor transfer

- **Status:** applied

**Owner direction · 2026-12-16 Pacific**

Starting point `51686c59da706a2688ca087a66f4452ab9383d45`. An explicit selection on a different monitor should put the cursor in the same relative position. Pressing the selected workspace again should keep the [D41 outline](HAL-DELTA-0020.md) steady. This supersedes the centering behavior in the [original inventory](../docs/discovery/P0-01-behavior.md). The latest destination still wins.

- Each absolute command advances intent before the check. The serial owner can skip a settled selection only when the committed slot, revision, selection and visibility match and no superseded move or pending departure needs settlement. This saves two frame censuses and avoids another focus, rail or outline change. A selected slot on another display can still require a cursor transfer.
- The optional [profile](../profiles/README.md) field `cursorFollowsWorkspace` defaults off. It is on in the original private profile. The [mapper](../apps/wm-session/WorkspaceCursor.swift) normalizes the original point against the whole [display bounds](https://developer.apple.com/documentation/coregraphics/cgdisplaybounds%28_%3A%29), rounds to the nearest interior destination point and checks readback after a single [direct move](https://developer.apple.com/documentation/coregraphics/cgwarpmousecursorposition%28_%3A%29). No synthetic key, button or event tap. Rebase hover after moving.
- Movement, a press or drag, a newer command, a 700 ms age, suspend, topology mismatch or a stream on either end cancels transfer. No retries. Hover, sends, window arrivals and closes do not move the cursor. Disable the field to keep workspace selection without transfer.

The owner confirmed both effects on the two-display Mac at `c2c34a0ec4e38944d83b0dd263171444b993420e`. The [repeat tests](../tests/wm/Navigation.swift) include a partial rejoin correction at `459d41b5131af6c0f77ec5629a2ef0dcdaa0ef3e`. See [mapping fixtures](../tests/wm/WorkspaceCursor.swift) and [costs](../docs/performance/navigation/README.md). These measurements exclude the physical key path and display presentation.
