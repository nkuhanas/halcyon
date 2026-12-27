# HAL-DELTA-0029 · D50 · Rapid transfers and independent window discovery

- **Status:** applied

**Owner direction and implementation evidence · 2026-12-17 Pacific**

Starting point `9a282cf291694ac815db36c579cf7b5c50728a08`. The owner reported a lost send from 12 to 4 followed immediately by selection, a stale rail, and windows overlooked when opened through application menus and Capture. Preserve the latest destination, the original target of a send, and the distinction between placement and attention. The native WM remains the sole writer. This uses the existing local private-API authorization. It grants no agent, input, screen recording or new macOS permissions.

[Operator guide](../docs/phases/WindowManager/README.md#sending-a-tile-to-a-hidden-split) · [Bar](../docs/phases/IndependentBar/README.md) · [Measurements](../docs/performance/arrivals/README.md)

## What changed

- In the old single pending slot, a workspace selection could displace a queued send. [OwnerInbox](../apps/wm-session/OwnerInbox.swift) keeps a bounded transfer ahead of the latest selection. Verify the original focused lifetime, activation and freshness before submission. A later number can supersede navigation without inheriting the transfer's authority. A late park requires two fresh matching samples. Never replay an uncertain write.
- [OwnerDesk](../packages/wm/OwnerDesk.swift) can park the outgoing tile on the current display and keep its new logical home. A cross-display resize waits for the destination's actual layout. On reveal, avoid shrinking an off-screen left park into empty space. If the taller frame cannot fit, require a safe crossing that does not overlap a neighbor. Observe the staged frame and the shrink. Only a proven remaining offset calls for a final position setter. [FrameSettlement](../apps/wm-session/FrameSettlement.swift) preserves the final geometry check and [Transactions](../apps/wm-session/Transactions.swift) requires fresh evidence before a new selection can finish an interrupted step.
- [New window discovery](../apps/wm-session/FreshWindows.swift) keeps recent births separate from focused windows, pre-existing hidden surfaces and launch tickets. Use public matches first. The [private number lookup](../apps/wm-session/Reattachment.swift) now has a separate path for a recent ordinary arrival when public matching is insufficient. Require two agreeing number-to-element matches, exact frame and lifetime checks, and an independent read before admission. The restart-only ambiguity rule in D43 remains separate. The new check never grants focus.
- The [bar](../apps/bar/Feed.swift) disables stale clicks immediately, keeps the prior page visibly stale and retries the authenticated feed in a finite burst. A session change invalidates stale retries. No fallback provider is involved. Optional discovery metrics and the previous worker's last frame issue keep prior status data decodable. No changes to profiles, shortcuts, existing home records, or rail protocol are required.

## Evidence

| Check | Result |
| --- | --- |
| Old transfer model | A fixture lost the queued transfer, parked on the destination and left a late reply uncertain. The original live interruption reported a parking mismatch. The fixture does not identify which key arrived first on that Mac. |
| Intermediate `16d9bc6` | The owner confirmed windows opened successfully. Four worker interruptions still occurred on switching. In two instrumented repeats the send committed, then the incoming tile settled two points above its requested origin. Both interruptions reported an origin mismatch followed by a changed frame. |
| Isolated reproduction | The [occupied destination test](../tests/wm/ConstrainedReveal.swift) failed with the same two errors on the intermediate implementation. Repeating the destination during the partial move also exposed an unverified continuation. The corrected implementation passes 19 crossing scenarios including delayed readback, all three interruption points, identical repeats, refusals and unrelated drift. |
| Other regressions | [Send and follow](../tests/wm/SendFollow.swift) covers 18 queue and dispatch races. [Arrivals](../tests/wm/FreshWindows.swift) covers eight placements and separate lifetime, ambiguity and retry tests. [Rail](../tests/bar/NativeRail.swift) covers expiry, replacement, bounded retries and stale clicks. |
| Signed `a29ad4e22db74cbdee4897acee4ce2c5255858e8` | The update preserved all ten homes, tile/float modes, visible pages and selection. The owner repeated the occupied 12 → 4 case and confirmed both tiles and the connected rail. The same initial two-point offset was observed, then corrected. Leaving and returning preserved both frames. At the sampled checkpoint there were 20 verified selections, eight matched pointer transfers and zero reconnects. |

## Boundaries and recovery

One successful live repeat does not establish universal application or display support. Missing or conflicting evidence can still withhold placement. Unexplained layout changes or lost authority can still retire the current writer. A new worker must reacquire exclusive ownership and revalidate the checkpoint before accepting work. No external WM is started. A repair uses the signed Halcyon update workflow. Never restore a stale checkpoint over newer owner work.

This records the reported behavior and observed checks. It does not declare blanket qualification of other applications or changes to the production gate.
