# HAL-DELTA-0012 · D33 · Stable personal signing for Halcyon WM

- **Status:** applied. [HAL-DELTA-0014](HAL-DELTA-0014.md) dropped the AeroSpace return path it kept

**Owner decision · 2026-12-15 Pacific (2026-12-16 UTC)**

Starting point `7426ca78991afc208fa9ba9178e148e8c54d1798`. The owner approved a local Halcyon code-signing key in their login Keychain and a check that a changed executable can keep its Accessibility approval. This extends the installation procedure in [D32](HAL-DELTA-0011.md). All existing single-writer, rollback, permission and desktop boundaries remain in force.

- One private signing identity for the personal WM. The key is non-exportable and the certificate has a digital-signature key usage, code-signing extended usage and no CA authority. No system-wide trust, permission reset or database edit. This is outside repository contents and ordinary builds. Signing-key authorization belongs to the owner. No other Keychain items are required.
- `tools/wm.sh prepare --local-signing` selects this identity for an existing installation under the install lock. It checks the default designated requirement for the WM bundle identifier and the certificate leaf, and pins the full public certificate by SHA-256 in local install metadata. Subsequent `prepare` upgrades reuse the pin. Missing keys, mismatches, signing failure and denied Keychain access must leave the old bundle intact. Do not silently downgrade to ad hoc signing.
- An initial signer migration can require one owner grant. Check the actual launch job on both sides of an update with different binary hashes. Matching code requirements alone do not prove continued Accessibility. The installer must still verify the new app before taking control. Losing or rotating this machine-local key needs a new explicit decision and may require a fresh grant.
- The existing AeroSpace return path remains available during installation and on failed handoff. No implicit rollback for the retired SketchyBar. No distribution identity, notarization or other machine is covered.

See the [installation guide](../docs/phases/WindowManager/README.md), [installer tests](../tests/wm_login.py) and [resident evidence](../docs/performance/wm/resident/README.md).
