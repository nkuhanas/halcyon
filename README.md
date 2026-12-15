# Halcyon

Halcyon is a personal macOS desktop suite for a keyboard-driven, two-display workflow. The proposed app brings window state, workspace rails, shortcuts and application rules together while each desktop function has one active owner.

**P0.0 is a draft.** AeroSpace still manages the live desktop. The first Halcyon executable proposed for P0.1 would observe it without moving windows. This checkout contains specifications, synthetic examples, offline checks and reserved source directories.

| Start here | What to look for |
| --- | --- |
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
```

Only dependency installation needs network access. Verification uses synthetic data and needs no macOS permissions.
