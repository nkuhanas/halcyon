# Halcyon

Halcyon is a proposed personal macOS desktop environment and machine control plane. The owner and trusted agents would share a typed model of the desktop, actions and verified outcomes. Each desktop function has one active owner.

**[P0 discovery is ready for owner review](docs/discovery/README.md).** AeroSpace still manages the desktop. The earlier P0.0 contract bundle remains a draft. This checkout contains research, specifications, isolated probes and offline fixtures. No production backend has been chosen.

| Start here | What to look for |
| --- | --- |
| [Discovery review](docs/discovery/README.md) | Findings, evidence, tradeoffs and next decision |
| [Owner decisions](docs/discovery/P0-08-decisions.md) | Open choices and recommendations |
| [Stabilization record](docs/runbooks/aerospace.md) | The focus crash, upgrade, live test and recovery procedure |
| [P0.0 review bundle](docs/phases/P0.0/02-contract-bundle.md) | First review, connected example and verification |
| [Master specification](SPEC.md) | Proposed behavior, ownership and open questions |
| [Phase register](docs/phases/README.md) | Scope, dependencies and acceptance criteria |
| [Contract register](contracts/README.md) | Desktop invariants and evidence requirements |
| [Glossary](docs/ontology/glossary.md) | Shared terminology |
| [Delta register](docs/deltas/README.md) | Changes to accepted requirements |
| [Contributing](CONTRIBUTING.md) · [Agent instructions](AGENTS.md) | Development and review workflow |

## Check the draft

With Python 3.11 or newer, run from the repository root.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r docs/phases/P0.0/requirements.txt
.venv/bin/python docs/phases/P0.0/verify_bundle.py
.venv/bin/python docs/discovery/verify.py
```

Only dependency installation needs network access. Verification uses synthetic inputs and recorded, redacted aggregates and needs no macOS permissions. The [discovery probes](docs/discovery/probes/README.md) are separate and opt-in.
