# Interactive handoffs on the M5

Owner-driven runs on 2026-12-15 Pacific, macOS 26.6.2, 16 GiB, two screens, Swift 6.3.3 release. Each interactive session ran the release WM's `trial <limit> --stats`. The first limit was 20 seconds and the rest 60. Do not automate a repeat. The guardian returned control to AeroSpace in every run. Returning control does not certify the attempted layout. Check the retained evidence with `python3 -B tests/wm_interactive.py`. Each full source revision is in [the archive](trials.json). No identifiers or user content are needed.

| Source | Seconds through return | Guard + WM CPU, one core | Median physical MiB | Result |
|---|---:|---:|---:|---|
| 36feb32 | 20.49 | 5.51% | 61.1 | Unverified receipt. No usable effect counters. |
| bdaa3c8 | 26.73 | 1.98% | 54.5 | Return passed. No new Ghostty windows despite processes starting. |
| adf46aa | 48.76 | 3.99% | 54.4 | 8/8 launches after startup activation fix, six visible splits. |
| ecbff72 | 8.44 | 5.73% | 60.2 | Early inventory stop at close, 12/13 compensation frames confirmed. |
| 82ecdf1 | 56.29 | 6.12% | 61.5 | 20 placed, 20 retired, 18 splits, 18 reflows. |
| e724ab3 | 9.19 | 6.61% | 23.5 | One launch, no verified placement, cursor on a different display. |
| e0dce2d | 53.72 | 5.53% | 24.6 | 11/11 launches and retirements, 20 verified hovers. Later frame check failed. |

The last two longer opening workloads had 18 and 10 visible splits. Median first observed surface to verified split went from 109.79 to 72.94 ms. Median shortcut receipt to verified tile went from 425.08 to 378.15 ms. Median first absence to verified reflow was 59.57 and 60.55 ms. In the last run, p95/max were 154.47/154.47, 473.32/473.32 and 132.28/132.28 ms respectively. Median launch submission to first observed surface was 302.07 ms. Median planning was 0.134 ms. Hover entry to verified focus was 43.51/53.03/61.36 ms median/p95/max. These are observations on different workloads. They do not isolate each optimization, measure key-to-photon time or establish a memory saving. Samples include display and app waits. The raw counters retain both mode subscriptions and the suspended vendor as separate task groups.

In the last run the final writer reported interruption and failed readback. All 11 compensation frames matched before resume. 9/11 matched after resume. The owner recalled navigating to Moonlight. The aggregate does not establish which target or stage failed. The bar lost its legacy banks as publication aged out. New checks cover bounded delayed readback and a native rail surviving 120 heartbeats without an incumbent report. Synthetic results do not certify the live stream or every app's frame constraints.
