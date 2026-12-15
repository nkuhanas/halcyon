# Halcyon

A personal, agent-native macOS desktop environment and machine control plane. The owner and authorized agents share typed resources, actions, evidence and a coordinated release. The owner retains ultimate authority. The long-term goal includes an owned desktop shell, layout engine, independent application policy and concurrent human and agent work.

**[Review G0.T · Production technology selection](docs/phases/G0.T/README.md)**

P0 discovery was accepted as a basis at `97f47e4eea46ea464454a1b06d1cbeb2267f2162`. [HAL-ADR-0001](docs/decisions/HAL-ADR-0001.md) recommends Swift-first after comparing Swift, Rust and a hybrid. **D23 awaits owner approval.** R1 implementation has not started. The existing desktop and AeroSpace remain authoritative. This repository contains evidence, specifications, offline checks and isolated lab experiments.

| Start here | Purpose |
| --- | --- |
| [Master specification](SPEC.md) · [Disposition](docs/phases/G0.T/disposition.md) | Current direction, decisions and authorization boundaries |
| [Technology decision](docs/decisions/HAL-ADR-0001.md) · [Measured results](docs/phases/G0.T/performance.md) | Selection, counterargument and comparative data |
| [Runtime and proposed tree](docs/phases/G0.T/architecture.md) · [Roadmap](docs/phases/G0.T/roadmap.md) | Shared session, read-only R1 and transfer gates |
| [Sovereignty](docs/phases/G0.T/sovereignty.md) · [Graphics](docs/phases/G0.T/graphics.md) · [Remote](docs/phases/G0.T/remote.md) | Mature ownership, concurrent use, trust and feasibility limits |
| [P0 discovery](docs/discovery/README.md) · [AeroSpace stabilization](docs/runbooks/aerospace.md) | Original behavioral evidence and existing recovery |
| [Original specification](SPEC-0.1.0.md) · [P0.0 review bundle](docs/phases/P0.0/02-contract-bundle.md) | Historical draft inputs and original hash inventory |
| [Phase register](docs/phases/README.md) · [Delta register](docs/deltas/README.md) | Current and superseded scope |
| [Contracts](contracts/README.md) · [Glossary](docs/ontology/glossary.md) | Original invariants, definitions and examples |
| [Contributing](CONTRIBUTING.md) · [Agent instructions](AGENTS.md) | Review and development workflow |

## Check the draft

Use Python 3.11+ from the root. Only environment preparation requires package access. With dependencies already available, run just the last three commands.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r docs/phases/P0.0/requirements.txt
.venv/bin/python -B docs/phases/P0.0/verify_bundle.py
.venv/bin/python -B docs/discovery/verify.py
.venv/bin/python -B docs/phases/G0.T/verify.py
```

The checks consume archived inputs, synthetic examples and recorded aggregates offline. They require no desktop permissions and grant no approval. [G0.T benchmarking](docs/phases/G0.T/lab/README.md) and [P0 probes](docs/discovery/probes/README.md) are separate and opt-in.
