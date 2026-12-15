# Reproduce the P0 evidence

These are individual discovery probes. The [offline verifier](../verify.py) never invokes them. Run from `docs/discovery` on the audited Mac with Python 3.11+ and the Swift toolchain. Set `dot` to the local dotfiles checkout containing `9abd2be28bbf3d4cd13c1584ccbf20607945782a`. Use a fresh private temporary directory. Review code and version guards before reruns. Output timings may vary.

## No desktop queries

```sh
dot="$HOME/code/dotfiles/arch-hyprland-dotfiles"
scratch="$(mktemp -d)"
python3 -B probes/reference.py "$dot" > "$scratch/reference.md"
diff -u evidence/reference.md "$scratch/reference.md"
python3 -B probes/glue.py "$dot"
python3 -B probes/splits.py "$dot" > "$scratch/splits.json"
diff -u evidence/splits.json "$scratch/splits.json"
swiftc -warnings-as-errors probes/transaction.swift -o "$scratch/transaction"
"$scratch/transaction"
```

The reference and glue readers access the named Git objects. The glue and split fixtures execute those pinned Bash sources with fake commands. They check the **old** race, insertion choices and failure effects deliberately. A corrected implementation needs a new expected trace. The IPC fixture starts a single child of itself.

## Isolated clients and AppKit

```sh
python3 -B probes/yazi_dds.py --default
python3 -B probes/yazi_dds.py --missing
python3 -B probes/yazi_dds.py --cold
python3 -B probes/yazi_dds.py
python3 -B probes/yazi_dds.py --wait-load
python3 -B probes/yazi_dds.py --tabs
python3 -B probes/yazi_dds.py --exec-tabs
swiftc -warnings-as-errors probes/local.swift -o "$scratch/local"
"$scratch/local"
swiftc -warnings-as-errors probes/accessibility.swift -o "$scratch/accessibility"
"$scratch/accessibility"
```

The Yazi test requires Homebrew `ya` and `yazi` 26.8.15. It uses a fresh private home, socket and PTYs, no user plugins and no broadcast. Cold, default and missing modes **measure** the returned item. Read the printed comparison even on exit zero. The tab modes report separate assertions for loaded and cold inactive tabs, stale numbers and invalid text. They send synthetic cases only inside the private fixture. No raw protocol replay against a live session is appropriate. Children are stopped on cleanup. The AppKit probe performs association lookups, writes a unique pasteboard, queries existing AX trust and exercises a hidden synthetic view. It never orders a window or modifies handlers. The separate Accessibility probe skips without existing trust. It addresses only its own child processes. A single synthetic checkbox is pressed in one, while two ambiguous controls are left unchanged in the other. A zero exit with `SKIP` is no evidence of action.

## Live observation only

These require a functioning current AeroSpace session. The queries issue 160 reads. Process sampling takes about two minutes and the separate idle reading takes five. Run samples separately from other probes. Do not pipe raw inventories to disk.

```sh
set -o pipefail
swiftc -warnings-as-errors probes/keycodes.swift -o "$scratch/keycodes"
aerospace config --get mode.main.binding --keys | "$scratch/keycodes"
swiftc -warnings-as-errors probes/identity.swift -o "$scratch/identity"
aerospace list-windows --all --format '%{window-id}%{tab}%{app-pid}%{tab}%{workspace-is-visible}' | "$scratch/identity"
swiftc -warnings-as-errors probes/platform.swift -o "$scratch/platform"
"$scratch/platform"
swiftc -warnings-as-errors probes/rail.swift -o "$scratch/rail"
"$scratch/rail"
python3 -B probes/queries.py "$dot"
python3 -B probes/sample.py
python3 -B probes/quiet.py
```

The rail estimate requires the current JetBrainsMono Nerd Font faces and measures only synthetic strings. The identity check only requests geometry from already-running, matched Ghostty instances if the caller is already AX-trusted. Close no applications and grant no access for a readback. Remove only the generated scratch outputs when finished. See [interpretation and limitations](../P0-05-feasibility.md).
