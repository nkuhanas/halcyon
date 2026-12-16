# Activity, shared UI and Capture costs

2026-12-16 Pacific · M5, 16 GiB · macOS 26.6.2 (25G83) · Swift 6.3.3, SDK 26.5 · SwiftPM release builds. This record covers [D38–D40](../../phases/SuiteUI/README.md). The workloads answer different questions. They do not qualify a frame deadline or a live recording.

## Changes delivered to the UI

[Control](ui-before.json) `e00d25a6386bdafa862760ffe133964e4cda561e` vs [candidate](ui.json) `ec916eb78fd6e727076c5cf5781dfcd916353c99`. The feed used to wait before every read. It now allows immediate work after idle and spaces consecutive starts by 15 ms, including time spent resolving the previous read. One in-flight read and one follow-up serve all views.

| Release workload | Control ms p50 / p95 / p99 / max | Candidate ms p50 / p95 / p99 / max |
| --- | --- | --- |
| 24 views, 25 ms quiet before each change | 21.282 / 24.087 / 24.503 / 26.617 | 2.749 / 3.561 / 4.876 / 22.954 |
| 1 view, submit immediately after delivery | 20.888 / 23.081 / 24.585 / 36.974 | 15.897 / 17.756 / 17.940 / 17.940 |
| 24 views, submit immediately after delivery | 20.815 / 23.432 / 23.817 / 25.471 | 16.527 / 18.099 / 18.353 / 19.026 |
| Six-row Activity card, swap palette and draw | 2.054 / 2.383 / 2.879 / 2.915 | 2.107 / 2.740 / 3.100 / 3.885 |

[Workload](../../../tests/desktop-ui/Cost.swift) starts before a private journal append and stops at the last observation callback. One process, one real feed, isolated signals and 96 retained rows. The quiet period is outside the sample. Five warmups then 100 consecutive checked deliveries per population, all reached the expected revision. The p95 improvement after quiet includes variation in write latency (p50 3.077 to 1.748 ms). Under back-to-back load both p95s still exceed the [10 ms ordinary publication aspiration](../../phases/G0.T/budgets.md). This is durable alert history with throttled work. Keep direct input and focus feedback on their own path.

The last row uses six warmups then 100 full renders of the detached AppKit view to a reusable bitmap. Redraw p95 **rose** by 0.357 ms. This does not measure a partial rail update, compositing, visible delivery, or the cost of 24 processes. UI rows record elapsed ns, append or apply ns, task CPU ns, task energy estimate nJ, current physical and resident bytes, and interrupt delta. Instrumentation includes clock and task samples. No subtraction of timer overhead.

## Post-acquisition work

[Capture samples](capture.json) use the same candidate revision. The [PNG fixture](../../../tests/capture/StillCost.swift) uses 32 synthetic color bands, private storage and a private pasteboard. It includes encoding, validation, file publication and copy/readback, excluding pixel acquisition and the real desktop. Five warmups and 100 completed saves per size. The last three fields here are peak task physical bytes, current resident bytes and PNG bytes.

| Size | ms p50 / p95 / p99 / max | CPU p95 ms | Estimated p95 mJ | Max physical MiB |
| --- | --- | --- | --- | --- |
| 1920 × 1080 | 14.492 / 15.658 / 16.235 / 16.248 | 15.694 | 105.584 | 17.829 |
| 3840 × 2160 | 55.489 / 58.142 / 75.184 / 75.325 | 57.708 | 389.590 | 45.485 |

The synthetic sizes fit the 30/80 ms post-acquisition proposals. Compression varies with content. No prior live still comparison, system energy conclusion or 100-frame authorized acquisition trial. The owner-operated initial app recorded two successful still saves. No image or clipboard was inspected. Live audio, MP4, GIF and camera-housing presentation remain separate checks.

### Same movie, two GIF exporters

The [paired runner](../../../tests/suite_cost.py) generates a 15-second, 800 × 450 H.264 clip with moving content. The control replays the former dotfiles `macos/scripts/capture.sh` export at `b9747acbbafe4adae75fbe3cac4a8b6390226f7b` with FFmpeg 9.0.1, Lanczos, palettegen and paletteuse. The native exporter uses the production media functions in a fresh check process. One warmup each, eight measured pairs with alternating order. The times include child launch, export and timing wrapper. Probe and quality checks follow the timed region. Medians use nearest rank, the fourth observation of eight.

| Export | Wall ms median / max | Child CPU ms median / max | Median peak physical MiB | Median peak RSS MiB | KiB | SSIM |
| --- | --- | --- | --- | --- | --- | --- |
| Former two processes | 1204.259 / 1345.556 | 1434.156 / 1534.511 | 35.000 | 48.312 | 604.386 | 0.998981 |
| Native | 323.827 / 418.283 | 284.335 / 332.380 | 12.672 | 59.344 | 422.065 | 0.996164 |

**3.72× as fast** for this export. CPU fell 80.2% and output size fell 30.2%. Peak RSS increased and quality declined slightly. Each decoded result retained 225 frames and 15 s. SSIM compares the last pair to the input, aligned by frame at 15 fps, YUV 4:4:4. Raw GIF rows are wall ns, CPU ns, max of per-process peak physical bytes, max of per-process peak RSS bytes and file bytes. These tiny samples do not establish tail behavior or visual quality on text-heavy tutorials.

## Running suite

[Before](desktop-before.jsonl) at `073bd3ecf303cfc64e2d04f25b261ae2f3adc0f6` and [after](desktop.jsonl) at `cbaf5d535e086252fad839e6eed3cda10417dcca`, before focus decoration. The original pair already had the activity journal. Each interval includes 241 observations over about one minute of ordinary use on two displays. Both the WM and bar include their supervisors. Capture idles without a process. No vendor standby process.

| Signed bar / WM | Median physical MiB, bar + WM cohort | CPU % of one core direct + reaped | Interrupt / package wakeups per second |
| --- | --- | --- | --- |
| 184770caaf10 / 944cc62acb7a | 36.362 | 1.568 + 0.544 | 29.194 / 11.776 |
| Same, second interval | 36.393 | 2.883 + 0.574 | 56.945 / 13.399 |
| 763631501ed5 / a63da7806a47 | 50.471 | 1.675 + 0.512 | 24.956 / 11.148 |
| Same, second interval | 50.424 | 1.634 + 0.505 | 24.718 / 10.823 |

**Observed memory regression** of about 14 MiB. The bar pair rose from 20.91 to 34.72–34.74 MiB and the WM pair stayed near 15.5–15.7 MiB. Session age, AppKit caches, interaction and prior presentations vary. Check another fresh session and repeated open/close before attributing retained memory to a component. No matched idle protocol, no whole-system power attribution, no inference of a wakeup saving. The 64 MiB shell proposal and paused-telemetry idle criteria remain separate.

## Reproduction and integrity

```sh
python3 -B tests/suite_cost.py --verify
out="$(mktemp -d)"
python3 -B tests/suite_cost.py --measure ui > "$out/ui.json"
python3 -B tests/suite_cost.py --measure media > "$out/capture.json"
# Optional, read-only, on an already running signed desktop
tools/profile-desktop.sh --live > "$out/desktop.jsonl"
```

Use Python 3.10+ and a clean source tree at each named revision. FFmpeg and ffprobe are only required for the paired measurement. [SHA256SUMS](SHA256SUMS) covers all five data files. The verifier checks hashes, dimensions, counts and sample structure independently of numerical targets. The six [verification scripts](../../phases/SuiteUI/README.md#build-and-check) passed in a clean checkout of the candidate. The subsequent status change also passed UI, bar and WM checks. The historical R1 misses and initial shadow planner skew miss remain on record. This suite does not rescore them or authorize additional desktop operations.
