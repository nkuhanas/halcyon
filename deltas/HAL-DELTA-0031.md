# HAL-DELTA-0031 · D52 · Power, Clipboard and System

- **Status:** applied

**Owner scope · 2026-12-17 Pacific**

The owner requested the remaining replacements except for the launcher and sessions. This covers Power, Clipboard and System in the existing suite. The software stays general and the owner's policy stays in ignored profiles. The request authorizes the cutover. It does not attest to a new login, live file submission, an administrator prompt, lid behavior, or a change to network policy.

Baseline `560390ae5c3f97cbc249676db42e2d5ffd3dbce2`. Native implementation `ac7a8129b20e02ab09fb630a79d6fd86086953a1`. Matched measurement tool `5d29b858701d05f9d657e1e14adc41d7f969a36e`.

[Guide and recovery](../docs/phases/Services/README.md) · [Profile](../profiles/README.md#system) · [Cost and qualification](../docs/performance/services/README.md)

## Change in responsibility

| Previously | Current contract |
| --- | --- |
| D28 login bar checked a separate display-awake job and used a script to repair it | The bar owns IOKit IDs, verifies their type and lifetime and supports time limits. The same sun control and Caps+I retain the explicit system-wide toggle. |
| D37 and D51 pinned private power, startup, restart and picker scripts | No executable hooks in the desktop or keyboard profile. System adds a data-only application list and optional network policy. Restart remains an explicit secondary choice with Cancel as the default. |
| D49 and D51 used an AppleScript file publisher, a ticket on disk and an external browser picker | Native Input publishes file URLs, holds one paste ticket in memory and checks the exact dialog and file evidence on a separate lane. The keyboard still handles only the original physical events. |
| The WM initiated login applications | The active login bar owns the per-login marker and background application requests. Halcyon WM owns placement and desktop recovery. Tailscale retains the tunnel. |
| No local text history | Optional bounded history stays in Input. Only Settings can ask for current previews. An explicit Enable gesture precedes clipboard access. |

The [typed requests](../packages/suite/Controls.swift) are shared by the bar, Input and Settings. Each resident owns a separate mutation domain. Local notifications only invalidate a read. They never carry content or authorize an action. No new service, automatic fallback, launcher UI, session registry, desktop writer, remote listener or terminal integration was added.

## Migration and evidence

Use [the checked release path](../tools/apps.py). Stage the private System plan before loading the bar. Its skip token must match this GUI login. Load native assertions and independently verify them before removing a previous display helper. Update the companion Yazi binding after installing the Input client. No automatic relinking of a personal dotfiles tree, remote hosts or existing terminal sessions is needed. A pre-existing Yazi process may require reopening to read its new keymap.

The [service qualification](../tools/verify-services.sh) covers lifecycle, stale requests, overload, startup suppression, power reconciliation, private pasteboards and malformed data. The signed service checks and process measurements are separate. A missed readback leaves an unknown result. A local launch, exit-node report or picker dismissal does not establish placement, public egress or upload. See the cost record for observed outcomes and pending checks. The existing [one-writer cutover policy](HAL-DELTA-0014.md) still applies. Repair or relaunch the affected Halcyon host without installing a second writer.

### Observed cutover · 2026-12-17 Pacific

The signed Settings, bar, Input and WM builds came from `26dfb6845850fc80e17124583f2e73cca0ec1fc6`. Companion revision `8fb44c217d14b22503c221da4aac2f5fb0cf808a` routes the Yazi selection and delegates startup. The update kept all eight window assignments, both visible workspace slots and the selected slot. The two rails reconnected. The bar matched the already enabled global sleep prevention setting. Independent power inspection found both native assertions before and after retiring the identified display helper. A separate two-second test assertion expired after 2,023 ms at readback.

Both signed clients received aggregate status. An unsigned client was refused at both endpoints. The two configured apps resolved locally. Enrollment skipped this login and the installed client reported a matching online exit. No startup requests or route changes were needed. History stayed off. Tests used isolated boards, disposable Yazi processes with a test sink and 54 Settings renders per build configuration. No personal clipboard, live file picker, Mac restart request or permission prompt was used for these checks.

The next login, live picker behavior, history under continuing paste permission, clamshell use and independent route verification remain open. The companion's full test run still has four pre-existing SSH retry errors and its read-only installation check still reports twenty pre-existing differences. Neither sessions nor the launcher changed.

### Privacy recheck

A synthetic late read showed that simply ignoring the old reply after **Clear history** still let a subsequent poll reimport the same clipboard generation. The active collector could also leave resumable consent behind at a profile boundary. Input `3441b2286bec594c6dec649c8de37544016b7112` samples the change count at Clear and ends consent on a stopped profile. [Regression cases](../tests/services/ClipboardChecks.swift) exercise another poll of the same generation, a later legitimate copy, a profile change while active and a profile change during overlapping lock and sleep. Only the signed Input app required another update. The [separate recheck](../docs/performance/services/README.md#installed-recheck) leaves the first measurement and its source identities intact.
