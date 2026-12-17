# HAL-DELTA-0031 · D52 · Power, Clipboard and System

**Owner scope · 2026-12-17 Pacific**

The owner requested the remaining replacements except for the launcher and sessions. This covers Power, Clipboard and System in the existing suite. The software stays general and the owner's policy stays in ignored profiles. The request authorizes the cutover. It does not attest to a new login, live file submission, an administrator prompt, lid behavior, or a change to network policy.

Baseline `560390ae5c3f97cbc249676db42e2d5ffd3dbce2`. Native implementation `ac7a8129b20e02ab09fb630a79d6fd86086953a1`. Matched measurement tool `5d29b858701d05f9d657e1e14adc41d7f969a36e`.

[Guide and recovery](../phases/Services/README.md) · [Profile](../../profiles/README.md#system) · [Cost and qualification](../performance/services/README.md)

## Change in responsibility

| Previously | Current contract |
| --- | --- |
| D28 login bar checked a separate display-awake job and used a script to repair it | The bar owns IOKit IDs, verifies their type and lifetime and supports time limits. The same sun control and Caps+I retain the explicit system-wide toggle. |
| D37 and D51 pinned private power, startup, restart and picker scripts | No executable hooks in the desktop or keyboard profile. System adds a data-only application list and optional network policy. Restart remains an explicit secondary choice with Cancel as the default. |
| D49 and D51 used an AppleScript file publisher, a ticket on disk and an external browser picker | Native Input publishes file URLs, holds one paste ticket in memory and checks the exact dialog and file evidence on a separate lane. The keyboard still handles only the original physical events. |
| The WM initiated login applications | The active login bar owns the per-login marker and background application requests. Halcyon WM owns placement and desktop recovery. Tailscale retains the tunnel. |
| No local text history | Optional bounded history stays in Input. Only Settings can ask for current previews. An explicit Enable gesture precedes clipboard access. |

The [typed requests](../../packages/suite/Controls.swift) are shared by the bar, Input and Settings. Each resident owns a separate mutation domain. Local notifications only invalidate a read. They never carry content or authorize an action. No new service, automatic fallback, launcher UI, session registry, desktop writer, remote listener or terminal integration was added.

## Migration and evidence

Use [the checked release path](../../tools/apps.py). Stage the private System plan before loading the bar. Its skip token must match this GUI login. Load native assertions and independently verify them before removing a previous display helper. Update the companion Yazi binding after installing the Input client. No automatic relinking of a personal dotfiles tree, remote hosts or existing terminal sessions is needed. A pre-existing Yazi process may require reopening to read its new keymap.

The [service qualification](../../tools/verify-services.sh) covers lifecycle, stale requests, overload, startup suppression, power reconciliation, private pasteboards and malformed data. The signed service checks and process measurements are separate. A missed readback leaves an unknown result. A local launch, exit-node report or picker dismissal does not establish placement, public egress or upload. See the cost record for observed outcomes and pending checks. The existing [one-writer cutover policy](HAL-DELTA-0014.md) still applies. Repair or relaunch the affected Halcyon host without installing a second writer.
