#!/bin/bash
# Optional network step, only for rerunning the Rust comparison. Never invokes an installer.
set -euo pipefail
umask 077
: "${1:?give the absolute path of an empty private directory}"
[[ "$1" = /* && -d "$1" && "$(uname -m)" = arm64 ]] || exit 64
cd "$1"
[[ -z "$(ls -A)" ]] || exit 65
here=$(pwd -P)
export GNUPGHOME="$here/verify"
mkdir "$GNUPGHOME" toolchain
dist=https://static.rust-lang.org/dist/2026-11-27
fetch() {
    curl -qfsSL --proto '=https' --proto-redir '=https' --retry 2 --max-time 300 "$1" -o "$2"
    printf '%s  %s\n' "$3" "$2" | shasum -a 256 -c -
}
fetch https://static.rust-lang.org/rust-key.gpg.ascii key.asc e54b09a439647e006b4831eec9785cbaaf3e07ab371c3a6ee6a68e1bdb9fbc6b
fetch "$dist/channel-rust-stable.toml" stable.toml 5b7037aed7436905b9c8ebc5af92554df9e045408a294a8f08f216ff7687d273
fetch "$dist/channel-rust-stable.toml.asc" stable.asc b100f300f29edd54e4d4382497eb260f92ac4c6cc84beabceb1a6867dfa8cdca
gpg --batch --no-options --dearmor -o key.gpg key.asc
gpgv --keyring "$here/key.gpg" --status-fd=1 stable.asc stable.toml |
    grep -F 'VALIDSIG 108F66205EAEB0AAA8DD5E1C85AB96E6FA1BE5FE '
python3 - <<'PY' > list
import tomllib
with open("stable.toml","rb") as f:
    manifest=tomllib.load(f)
for k in ("rustc","cargo","rust-std","rustfmt-preview"):
    component=manifest["pkg"][k]["target"]["aarch64-apple-darwin"]
    print(component["xz_url"],component["xz_hash"])
PY
while read -r url hash; do
    file=${url##*/}
    fetch "$url" "$file" "$hash"
    tar -xf "$file"
    root=${file%.tar.xz}
    component=$(cat "$root/components")
    for path in bin lib share libexec; do
        if [[ -d "$root/$component/$path" ]]; then
            mkdir -p "toolchain/$path"
            cp -R "$root/$component/$path/." "toolchain/$path/"
        fi
    done
done < list
# Supply the runtime path expected by the archive's rust-objcopy in this temporary layout.
ln -s ../../../libLLVM.dylib toolchain/lib/rustlib/aarch64-apple-darwin/lib/libLLVM.dylib
toolchain/bin/rustc -Vv
toolchain/bin/cargo -V
toolchain/lib/rustlib/aarch64-apple-darwin/bin/rust-objcopy --version
