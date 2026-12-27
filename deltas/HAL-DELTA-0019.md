# HAL-DELTA-0019 · D40 · Shared native UI and events

- **Status:** applied

**Owner direction · 2026-12-16 Pacific**

Starting point `39d2615c7ae7827b6124f73330a6ca90acc9f23e`. Establish the reusable event bus and common UI engine early for the bar, notifications and application surfaces. Continue the profile and appearance boundary in D37 and the shared state rule in §6 of the master specification. The owner named their Eventide Runtime experience as a reference.

[HAL-ADR-0002](../docs/decisions/HAL-ADR-0002.md) records the engineering contract. This is an internal SwiftPM interface. It leaves host choice, local authority and the existing software release model intact.

| Revision | Delivered behavior |
| --- | --- |
| `5f1a479c108b10e33f5bc10c7916393e316ed71a` | Per-user wake signals, typed resolver, source cursor and explicit history gaps |
| `25b995b23405d4d30efb1fd966f1a9395b5ab2fa` | Shared UI components, observation scopes, six surface roles and presentation deadlines |
| `eac1c268ead5ab9ec940d6b592698ad24556c8d7` | Interactive clock history, passive notifications, filtering, local mute and display fencing |
| `930852cd9e62623944c1492534297494e18b1c3e` | Scope and lifetime checks on Capture presentation invalidation |
| `ec916eb78fd6e727076c5cf5781dfcd916353c99` | Prompt read after idle with bounded consecutive reads |
| `cbaf5d535e086252fad839e6eed3cda10417dcca` | Expose connection health through the existing signed bar status path |

[UI checks](../tools/verify-ui.sh) and [measurements](../docs/performance/ui-capture/README.md) separate synthetic trials and observed cost. A failed UI subscription leaves native bars, workspaces, capture controls and the local log accessible independently. Dismiss or mute notices in the bar, or repair the host through D36. No new login service, Notification Center permission, arbitrary alert payloads or control endpoint.
