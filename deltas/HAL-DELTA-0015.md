# HAL-DELTA-0015 · D36 · Personal app maintenance

- **Status:** applied

**Owner decision · 2026-12-16 Pacific**

Starting point `d72399c86ba345ad748f6bbb25941d0f5ae549b1`. Extend [D33](HAL-DELTA-0012.md) to use the existing local signing key across approved Halcyon apps. Preserve separate app identifiers, executable verification, permission grants and release manifests. The owner authorized two test signatures and use of Apple's `codesign` with this key. This neither provisions a new key nor extends WM Accessibility to any other process.

[Maintenance tooling](../tools/apps.py) at `4dfb39f9be70c8ecfd2cde2481c4cefe3b4e1240` supports the WM and bar. The enrolled signer is pinned by the SHA-256 digest of its public certificate. A staged copy must verify under its own designated requirement and that signer before retirement of an installed binary. The bar uses release directories. The WM keeps its installed bundle location. A repair reuses installed artifacts and does not rebuild. A build is never an implicit installation. Invalid identity, changed bytes or a running competing manager block maintenance. Follow [D35](HAL-DELTA-0014.md) for failure handling.

The key initially listed Apple's code signer as a trusted client but lacked its partition permission. After the owner approved the key-specific request, two separate signatures completed without further interaction. Both updated apps also verified under their own identifiers. The Accessibility grant continued working after changing the WM binary. No system trust changes, password arguments, broad ACL changes or Keychain export. A locked Keychain or a rotated key may still prompt. Other programs acting as this user can invoke Apple's code signer. Treat code and build inputs as trusted before signing. This is local development identity, unsuitable for distribution.

- [Apple's key access model](https://developer.apple.com/documentation/security/access-control-lists) and [the security command's signing partition requirement](https://github.com/apple-oss-distributions/Security/blob/main/SecurityTool/macOS/security.1#L809)
- [Isolated tests](../tests/personal_release.py) cover substitution, failure before stopping, rebuild boundaries, repair and enrollment. `tools/apps.sh signing-check` verifies copies of installed apps, never a caller-supplied executable.
- New products must define a fixed identifier, release path, signature and health checks, process ownership, interruption behavior and an independently tested repair. Key rotation and additional privileges need explicit review.
