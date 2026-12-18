# Native qualification beyond Command Line Tools

R1 ships a terminal workflow. The [build](../../../tools/build.sh) and [offline checks](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tools/verify.sh) use SwiftPM with no fetched production dependency. [Sanitizers](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tools/sanitize.sh) additionally need a local graphical login to qualify isolated sockets. The [evidence](05-verification-evidence.md) was obtained without full Xcode. This plan grants no installation, recording, new permissions or distribution.

## Preflight and host reservation

Use **Xcode 26.6 (17F113)**, the final [Apple release](https://developer.apple.com/news/releases/release-20260625a/). Apple's [support matrix](https://developer.apple.com/xcode/system-requirements/) lists Tahoe 26.2 through 26.x for the build host, SDK 26.5 and Swift 6.3. Verify the exact 6.3.3 patch and SDK build with the installed binaries. A different patch is an explicit toolchain delta. The app deployment floor remains macOS 26.0 arm64.

| Prerequisite | Check or action after owner approval |
| --- | --- |
| Disk | Budget **50 GiB free** as a planning reserve. Allow 10 for the download, 20 to expand and stage, 8 for build products and symbols and 12 for short traces. These are estimates. Check the actual download, `df -h` on the destination and measured app size first. Increase headroom if required. Exclude optional simulators and model downloads |
| Provenance | Use [Apple Developer downloads](https://developer.apple.com/download/all/) with an authorized Apple account. Verify the signed archive and the expanded application before use. Keep the pinned app beside other toolchains. No change to global `xcode-select` |
| Administration | Obtain separate approval to install, accept license terms and complete first launch and required components. Stop if a new privacy grant, Developer Tools consent, privileged collection or broad recording is needed. See [Apple's component guide](https://developer.apple.com/documentation/Xcode/downloading-and-installing-additional-xcode-components) |
| Release | Device identity, Apple Development identity and distribution identity are separate. No signing key, Developer ID membership, notary credential or entitlement is required for today's ad hoc executable |

After provisioning, run from a clean checkout. A process-local developer path also allows immediate rollback to CLT by ending the subshell.

```sh
(
  set -eu
  export DEVELOPER_DIR=/Applications/Xcode_26.6.app/Contents/Developer
  test -x "$DEVELOPER_DIR/usr/bin/xcodebuild"
  xcodebuild -version
  xcrun swiftc --version
  xcrun --sdk macosx --show-sdk-build-version
  xcrun --find xctrace
  xcrun xctrace list templates
  printf 'import Testing\nimport XCTest\n' | xcrun swiftc -swift-version 6 -typecheck -
  tools/verify.sh
)
```

If the module probe fails, check the package test environment independently in a disposable package using `swift test` before assuming a missing framework. Preserve the executable suites even then. No new testing runtime belongs on the product dependency path.

## Continuous verification from the command line

1. **Every change** on a trusted native arm64 runner with the pinned SDK and Python 3.11+ runs `tools/verify.sh` in a clean checkout. Fail on a mismatched compiler, dependency graph, fixture oracle, sanitizer report in its lane, signature or performance guard. Run the historical validators in the [root guide](../../../README.md#check-the-historical-bundles) with their separate pinned environment. Compare two clean builds by toolchain, dependency graph, executable architecture, normalized contract transcripts and behavior. Record executable hashes per build. Debug paths and ad hoc code identities may differ across checkouts.
2. **Full Xcode job** adds Swift Testing parameterized and randomized reducer suites using the same language-neutral fixtures. Use XCTest for performance metrics and later opt-in UI lifecycle cases where supported. [Apple's testing guidance](https://developer.apple.com/documentation/xcode/adding-tests-to-your-xcode-project) covers the two frameworks. Use `xcrun swift test -c debug` and `-c release` when those targets exist, then `xcodebuild test -scheme … -destination 'platform=macOS,arch=arm64' -resultBundlePath …` for the future app's shared test plan. R1 has executable tests only.
3. **Paired hardware qualification** runs on an eligible, dedicated console login, never on untrusted pull request code. Recheck active toolchain, power source, throttling, display count and backend identity. Compare normal release runs first, then instrumented diagnostic runs separately. Use `tools/sanitize.sh`, the [isolated native probes](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/isolated.py) and only explicitly scheduled, authorized real-provider trials. No private samples in runner logs. Repeat on the M5 Max/64 GiB before increasing limits. A hosted macOS image alone cannot qualify this desktop.
4. **Promotion** requires clean source, named revisions and normalized aggregate artifacts. No auto-deployment, login registration, remote endpoint or unattended collector. Require full profiling before qualifying a production shell, WM or sustained graphical allocation.

## Instruments and automated traces

Use a private directory, disjoint from Git. Query `xcrun xctrace help record`, `help export` and template names on the approved installation. This is a proposed script fragment following the [xctrace manual](https://keith.github.io/xcode-man-pages/xctrace.1.html). It has **not** run under CLT. Profile only a disposable or explicitly authorized target. Never substitute all processes when attaching fails.

```sh
umask 077
out="$(mktemp -d)"
xcrun xctrace record --template 'Time Profiler' --time-limit 20s \
  --output "$out/cost.trace" --launch -- "$PWD/.build/release/halcyon-check" costs
xcrun xctrace export --input "$out/cost.trace" --toc --output "$out/toc.xml"
```

In the full-toolchain lane, parse the table of contents, select **only** supported CPU and signpost tables by schema, then `xcrun xctrace export --input "$trace" --xpath "$selector" --output "$out/selection.xml"`. Pin the selector to that Xcode build. Fail on absent tables, unsymbolicated samples, dropped signposts, excessive observer effect or an unexpected target. Match UUIDs with `xcrun dwarfdump --uuid` and retain local dSYMs. Repeat with `--attach` to the checked, owned observer in a separate run and drive the identical workload. Confirm exit of every target and delete private traces after extracting redacted aggregates. Exported XML can contain paths and activity.

| Diagnostic run | What would qualify it |
| --- | --- |
| [Time Profiler](https://developer.apple.com/documentation/Xcode/analyzing-cpu-profiles-with-call-tree-views), Points of Interest, System Trace | Identify queue wait, executor stalls, CPU by stack, lock contention, kernel handoff and provider time. Separate successful, denied, stale, interrupted and cancelled work. Pair every run with uninstrumented timing |
| Allocations, Leaks, VM Tracker | Compare 5 warmed cycles to 100 churn cycles plus 60 s settle. Track allocation count and bytes by backtrace, surviving objects, mapped buffers, lifetime footprint, RSS, task ledger and FDs. Reconcile against `proc_pid_rusage` and Darwin heap counters. Heap in use is not total allocated bytes |
| Energy and wakeups | Match absent, idle, active and stress intervals with identical displays, brightness, thermal conditions and power source. Randomize paired order. Measure interrupt and package wakeups separately. Check whole-system energy with a calibrated external meter or separately approved instrument, quantify noise and confidence interval. If it spans the proposed increment, report inconclusive. No privileged power sampling in R1 |
| [Hangs](https://developer.apple.com/tutorials/instruments/getting-started-with-hang-analysis) | Inject a blocked provider, Security check delay and blocked subscriber in fixtures. Inspect the owner lane and later the AppKit main thread independently. Correlate waiting stacks with missed deadlines, check bounded teardown and rule out cross-lane wait cycles |
| Signatures | Qualify development-signed app, CLI and each helper separately, sign nested code inside out, verify with `codesign --verify --strict --verbose=2`. Test wrong team, stale helper, downgrades, key rotation and rollback. An app, CLI and XPC helper have different hashes. Designate each exact role before replacing today's identical-build rule. Require hardened runtime, minimal entitlements, separate Developer ID, [notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/), stapling and a clean-host Gatekeeper run before external distribution. Upload requires separate authorization |

## Causal timeline

`CLOCK_MONOTONIC` nanoseconds on a single Mac anchor deadlines, evidence ages and stage durations. Do not compare absolute ticks between hosts, boots or instruments without calibration. Scope connection and admission numbers to the runtime session and observation sequences to provider epoch. Preserve separate client request ID, source sequence and committed revision. [Signposting](../../../packages/system/Clock.swift) uses `local.halcyon` with numeric identifiers. A repeated read can share a provider attempt. Do not deduce intent from timing.

- Current points include receipt, authentication interval, enqueue, admission, read dispatch, provider interval/return, reducer commit, publication, projection, encode, outcome, final socket write and client receipt. See the [runtime contracts](02-contract-bundle.md). Connection checks precede parsing. A provider interval in the worker has its own interval ID. Correlation currently uses one in-flight attempt, owner markers and the bounded journal. No distributed tracing claim.
- Before a real effect, propagate a causal token into the helper plus explicit fan-in links for joined refreshes. Add device event time and receipt, intent generation, plan, backend dispatch and acknowledgement, separately observed WindowServer effect, rendered frame and presentation callback. Verify clock alignment across each boundary. Correlate signposts with an independent visible marker or hardware timing under an authorized live protocol. A dispatch, compositor callback and a human-visible photon are distinct measurements.
- Never log input payloads, titles, terminal text, document contents, raw resource names or persistent machine identifiers. Qualify instrument overhead and restrict the result to stage durations and counts. Timing in this slice cannot establish input-to-presentation latency.
