# HAL-DELTA-0008 · D29 · RAM process controls

- **Status:** applied

**Owner decision, 2026-12-15** · Clicking RAM should list processes by memory use, largest first, and allow the owner to end a process. This expands the native bar at `a31d995fd62bb43e9719a432c2cd57331ba42437`. It grants no standing permission to terminate an application on the owner's behalf.

**Implementation** · [RAM panel](https://github.com/nkuhanas/halcyon/commit/d221b6b93f07271a488acf51e2b86bbb6e9fafc0), [workload](https://github.com/nkuhanas/halcyon/commit/e934cfe1a055d68fe5fa13ee58880be6144fbc68) and [bounded rendering](https://github.com/nkuhanas/halcyon/commit/55580e904dc11ab4d01e92ab4a220ad6fb0d53d7). On-demand local inspection, pause, explicit review, graceful quit or stop, and a separate force option. Resolve a single current process lifetime. Reject unknown access, protected rows and expired or changed targets. Never queue a retry or escalate automatically.

**Limits** · No process rows or command lines in logs, agent views or CLI output. No automated signals to existing apps. Isolated tests use only disposable children. No new permissions. Closing the panel cancels unissued decisions. A delivered exit request cannot be undone. See [owner controls and recovery](../docs/phases/IndependentBar/README.md) and [measurements](../docs/performance/README.md).
