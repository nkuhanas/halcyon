#!/bin/bash
# Builds halcyon and halcyond for Linux in a container on this Mac, and installs them on one machine (D57).
#   tools/linux.sh check            build debug and run the scope and operations checks in the container
#   tools/linux.sh install <host>   build release, copy the committed version over ssh and start its user services
#   tools/linux.sh status <host>    what is installed and running there
# The container has its own colima profile, stopped again after the run, and never changes the default Docker context.
# On the machine it writes only to the owner's home. It never runs sudo and never restarts the tmux server.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
profile=halcyon-linux
image=halcyon-linux:swift-6.3.3
docker=(docker --context "colima-$profile")
programs='' started=''

# A virtual machine this run started stops with it, unless another run still has a container in it.
finish() {
    [[ -z "$programs" ]] || rm -f "$programs"
    [[ -z "$started" || -n "$("${docker[@]}" ps -q)" ]] || colima stop "$profile" || echo "colima profile $profile is still running" >&2
}
trap finish EXIT

# The owner's own ssh command, from machine.json, or the first one on the path.
ssh_command() {
    python3 - <<'PY'
import json, os
try: value = json.load(open(os.path.expanduser("~/Library/Application Support/Halcyon/Agents/machine.json"))).get("ssh")
except FileNotFoundError: value = None
print(os.path.expanduser(value or "ssh"))
PY
}

prepare() {
    if ! colima status "$profile" >/dev/null 2>&1; then
        started=1
        colima start "$profile" --activate=false --arch aarch64 --vm-type vz --vz-rosetta --cpu 8 --memory 8 --disk 40
    fi
    "${docker[@]}" image inspect "$image" >/dev/null 2>&1 || "${docker[@]}" build --platform linux/amd64 -t "$image" - <<'DOCKER'
FROM swift:6.3.3-bookworm
RUN apt-get update -qq && apt-get install -y -qq libsqlite3-dev tmux git procps openssh-client \
    && useradd -m builder && install -d -o builder /build /work
USER builder
WORKDIR /work
DOCKER
}

# Runs a script in a fresh container that holds these sources and the build cache.
contained() {
    COPYFILE_DISABLE=1 tar --no-xattrs -C "$repo" -cf - Package.swift packages apps integrations tests tools \
            docs/phases/Agents/operations-v1.schema.json \
        | "${docker[@]}" run --rm -i --init --platform linux/amd64 -v halcyon-linux-build:/build "$image" \
            bash -c "set -euo pipefail; tar -xf - -C /work; $1"
}

case "${1:-}" in
check)
    prepare
    contained '
        for product in halcyond halcyon halcyon-scope-check halcyon-operations-check; do
            swift build --scratch-path /build/check --product $product > /tmp/log 2>&1 || { grep -E "error" /tmp/log | head -n 20; exit 1; }
        done
        /build/check/debug/halcyon-scope-check
        /build/check/debug/halcyon-operations-check'
    ;;
install)
    host="${2:?usage: tools/linux.sh install <ssh host>}"
    git -C "$repo" diff --quiet HEAD -- apps packages Package.swift || { echo "commit the operations code first" >&2; exit 1; }
    version="$(git -C "$repo" rev-parse --short=12 HEAD)"
    prepare
    programs="$(mktemp -t halcyon-linux)"
    # Swift's libraries go into the programs. The machine needs only glibc, SQLite, git and tmux.
    contained '
        for product in halcyond halcyon; do
            swift build -c release --static-swift-stdlib --scratch-path /build/release --product $product 1>&2
        done
        cd /build/release/release && strip -o /tmp/halcyond halcyond && strip -o /tmp/halcyon halcyon
        tar -C /tmp -cf - halcyon halcyond' > "$programs"
    script="$(sed "s/'/'\\\\''/g" "$repo/tools/linux-install.sh")"
    "$(ssh_command)" "$host" "sh -c '$script' install $version" < "$programs"
    ;;
status)
    host="${2:?usage: tools/linux.sh status <ssh host>}"
    "$(ssh_command)" "$host" 'readlink ~/.local/lib/halcyon/current; systemctl --user is-active halcyond halcyon-tmux; ~/.local/bin/halcyon status | head -4' </dev/null
    ;;
*)
    echo "usage: tools/linux.sh check | install <ssh host> | status <ssh host>" >&2
    exit 64
    ;;
esac
