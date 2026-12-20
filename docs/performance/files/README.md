# Halcyon Files · measured cost

[Decision D49](../../../deltas/HAL-DELTA-0028.md) · [Operation and checks](../../phases/Files/README.md) · [Samples](terminal.json) · [Integrity](SHA256SUMS)

## Opening Yazi in a terminal

Measured on Apple M5, 16 GiB, macOS 26.6.2 (25G83), Swift 6.3.3, SDK 26.5 (25F70), optimized signed Files at `2a3a3eab75e4ea7200995a38b46d06748bc22605` with Yazi 26.8.15. The control used the existing interactive configuration and its Catppuccin Mocha flavor. The treatment ran the signed `terminal` entry, loaded the owner's active Poimandres Storm palette and replaced its process with the same Yazi binary. Both used identical startup scripts, keymaps, plugins and metadata layout. The two treatments include different theme parsing costs.

Two warm-up pairs preceded 24 measured pairs, alternating which ran first. The first frame is when the private PTY has emitted both the fixture filename and the Modified label. Each trial checks the label RGB. The display, real keyboard, shell dispatch, Ghostty, compositor, Launch Services, live reload and desktop routing are outside this measurement. Both runs have a fresh private runtime, cache and state directory. That custom runtime disables desktop registration. The test exercises the current profile, does not switch themes, and keeps only counters.

| Metric | Direct p50 / p95 / max | Files p50 / p95 / max | Paired difference p50 / p95 / max |
| --- | ---: | ---: | ---: |
| Time to terminal output, ms | 46.640 / 48.937 / 49.321 | 61.064 / 62.747 / 63.720 | +13.520 / +18.242 / +20.884 |
| Process CPU, ms | 56.116 / 58.455 / 58.957 | 63.252 / 65.345 / 65.736 | +7.539 / +9.621 / +9.858 |
| Physical footprint, KiB | 13,296 / 13,392 / 13,456 | 12,544 / 12,656 / 12,736 | −752 / −560 / −320 |
| Resident size, KiB | 28,736 / 28,848 / 28,896 | 28,000 / 28,128 / 28,176 | −752 / −560 / −304 |

Each difference is Files minus direct **within one pair**. Statistics use nearest rank. CPU is cumulative user plus system time from `proc_pid_rusage`. CPU and memory are sampled 100 ms after the frame in the same process lifetime. Transient children such as a preview helper are excluded. The sample supports an extra startup cost and a smaller footprint at that instant. It does not establish an idle, peak, energy or system-wide saving. No Files collector or shell wrapper remains running alongside Yazi.

## Desktop handoff

A separate signed run on 2026-12-17 Pacific used a fresh `open -R` scratch request, on an owner workspace with nine pre-existing windows. An independent probe found the expected receiver, correct workspace, Storm palette, a loaded second-row hover and no selection. The cold check took 1,347.3 ms including application creation, polling, independent DDS and workspace readback. The subsequent verified same-folder request took 50,196 µs. Creating a tab for another directory took 63,120 µs. Both used the Files receipt clock, excluding CLI startup. The first tab stayed intact. The exact test terminal exited, the original nine homes and active workspace survived, and Files exited. These are individual observations on different paths. Do not treat them as percentile estimates or subtract them to claim a speedup.

The independent pair of Yazi peers exercised one addressed reveal, eight surveys and three decoys in 56.25 ms with the initial adapter. Reproduction and authorization are separate from measurement integrity. These results do not establish a speed advantage over Finder. The system still handles some ordinary directory requests.

## Reproduce

```sh
python3 -B tests/files_cost.py
```

This verifies the hash, sample shape, order and workload accounting and recomputes the table. To collect a **separate** cohort on an opted-in Mac, use the signed matching installation and the normal local Yazi configuration with its metadata row, standalone Mocha and Storm active. The measurement runs 52 disposable local PTYs. It reads the profile and can refresh the generated palette files. Keep the archived data intact.

```sh
python3 -B tests/files_cost.py --sample > /path/to/new-cohort.json
```
