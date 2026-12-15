# Agent instructions

Read [README](README.md), [CONTRIBUTING](CONTRIBUTING.md), [SPEC](SPEC.md) and the relevant [phase package](docs/phases/README.md). Check Git status and preserve unrelated work.

- Keep owner decisions separate from proposals and test outcomes. Never infer acceptance from a passing verifier.
- Use the [glossary](docs/ontology/glossary.md) and trace changed requirements to contracts, examples and tests.
- Keep desktop experiments opt-in. Offline checks must work without touching the live desktop. Keep raw diagnostics and personal configuration outside Git.
- Preserve the existing dotfiles ownership boundary. A Halcyon build must never install, relink, stop or restart another tool implicitly.
- Prefer small coherent changes. Run the applicable checks and review the staged diff before a Conventional Commit.
