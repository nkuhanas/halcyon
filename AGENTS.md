# Agent instructions

Read [README](README.md), [CONTRIBUTING](CONTRIBUTING.md), [SPEC](SPEC.md) and the relevant [phase package](docs/phases/README.md). Check Git status and preserve unrelated work.

- Keep owner decisions separate from proposals and test outcomes. Never infer acceptance from a passing verifier.
- Use the [glossary](docs/ontology/glossary.md) and trace changed requirements to contracts, examples and tests.
- Keep desktop experiments opt-in. Offline checks must work without touching the live desktop. Keep raw diagnostics and personal configuration outside Git.
- Extract durable macOS behavior into reusable Halcyon apps. Put personal choices in the ignored `profiles/local/` tree. Use [the profile contract](profiles/README.md) and an independent second profile for tests. Never read a live profile in headless fixtures.
- Use `HalcyonAppearance`, semantic colors and `ThemeSelection` for visible surfaces. Test both palettes, live invalidation, state retention, and profile isolation. Keep historical qualification images unchanged.
- Maintain one active implementation after each approved cutover. Use the shared release checks. Record replacement cost with explicit workloads and limitations.
- Preserve the existing dotfiles ownership boundary. A Halcyon build must never install, relink, stop or restart another tool implicitly.
- Prefer small coherent changes. Run the applicable checks and review the staged diff before a Conventional Commit.
