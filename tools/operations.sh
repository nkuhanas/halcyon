#!/bin/bash
# Installs halcyon and halcyond on this Mac, as an explicit owner action (D57).
#   tools/operations.sh install   build release, place the version, switch `current`, write the LaunchAgents,
#                                 restart halcyond only; the tmux server is started once and never restarted
#   tools/operations.sh status    what is installed and running
# It never touches another tool's files or services.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
lib="$HOME/.local/lib/halcyon"
bin="$HOME/.local/bin"
agents="$HOME/Library/LaunchAgents"
settings="$HOME/Library/Application Support/Halcyon/Agents"
domain="gui/$(id -u)"
daemon_label="io.halcyon.halcyond"
tmux_label="io.halcyon.tmux"
path="$bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

plist() { # label, log name, program arguments...
    local label="$1" log="$2"; shift 2
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n'
    printf '  <key>Label</key><string>%s</string>\n  <key>ProgramArguments</key>\n  <array>\n' "$label"
    for argument in "$@"; do printf '    <string>%s</string>\n' "$argument"; done
    printf '  </array>\n  <key>RunAtLoad</key><true/>\n  <key>KeepAlive</key><true/>\n  <key>ProcessType</key><string>Background</string>\n'
    # Runners and tmux panes outlive a restart of their parent.
    printf '  <key>AbandonProcessGroup</key><true/>\n'
    printf '  <key>EnvironmentVariables</key><dict><key>PATH</key><string>%s</string></dict>\n' "$path"
    printf '  <key>StandardErrorPath</key><string>%s/logs/%s</string>\n</dict>\n</plist>\n' "$settings" "$log"
}

loaded() { launchctl print "$domain/$1" >/dev/null 2>&1; }

case "${1:-}" in
install)
    cd "$repo"
    tools/build.sh release halcyon >/dev/null
    tools/build.sh release halcyond >/dev/null
    out="$(swift build -c release --show-bin-path)"
    version="$(git rev-parse --short=12 HEAD)$(git diff --quiet HEAD -- apps packages Package.swift || echo -dirty)"
    mkdir -p "$lib" "$bin" "$agents" "$settings/logs"
    stage="$(mktemp -d "$lib/.stage.XXXXXX")"
    cp "$out/halcyon" "$out/halcyond" "$stage/"
    codesign --verify --strict "$stage/halcyon" "$stage/halcyond"
    rm -rf "$lib/$version"
    mv "$stage" "$lib/$version"
    python3 -c 'import os,sys; t=sys.argv[2]+".new"; os.path.lexists(t) and os.remove(t); os.symlink(sys.argv[1], t); os.replace(t, sys.argv[2])' "$version" "$lib/current"
    for tool in halcyon halcyond; do
        [ -e "$bin/$tool" ] && [ ! -L "$bin/$tool" ] && { echo "$bin/$tool exists and is not Halcyon's link; leaving it" >&2; exit 1; }
        ln -sfn "$lib/current/$tool" "$bin/$tool"
    done
    # The short name for `halcyon open`.
    if [ -e "$bin/hal" ] && [ ! -L "$bin/hal" ]; then echo "$bin/hal exists and is not Halcyon's link; leaving it" >&2
    else ln -sfn "$lib/current/halcyon" "$bin/hal"; fi
    conf="$("$bin/halcyond" tmux-conf)"
    plist "$daemon_label" halcyond.log "$bin/halcyond" serve > "$agents/$daemon_label.plist"
    plist "$tmux_label" tmux.log "$(command -v tmux)" -L halcyon -f "$conf" -D > "$agents/$tmux_label.plist"
    plutil -lint "$agents/$daemon_label.plist" "$agents/$tmux_label.plist" >/dev/null
    # launchd pins a loaded service to its program's signature and kills any other build, so the service is loaded again.
    if loaded "$daemon_label"; then
        launchctl bootout "$domain/$daemon_label" || true
        for _ in $(seq 100); do loaded "$daemon_label" || break; sleep 0.1; done
    fi
    launchctl bootstrap "$domain" "$agents/$daemon_label.plist"
    loaded "$tmux_label" || launchctl bootstrap "$domain" "$agents/$tmux_label.plist"
    for _ in $(seq 50); do "$bin/halcyon" status >/dev/null 2>&1 && break; sleep 0.1; done
    echo "installed $version"
    "$bin/halcyon" status >/dev/null || { echo "halcyond did not start; see launchctl print $domain/$daemon_label" >&2; exit 1; }
    "$bin/halcyon" status | head -3
    # Keep the three newest versions.
    ls -1t "$lib" | grep -v '^current$' | grep -v '^\.' | tail -n +4 | while read -r old; do rm -rf "${lib:?}/$old"; done
    ;;
status)
    echo "current: $(readlink "$lib/current" 2>/dev/null || echo none)"
    for label in "$daemon_label" "$tmux_label"; do
        if loaded "$label"; then echo "$label: $(launchctl print "$domain/$label" | awk '/state =|pid =/ {printf "%s ", $0}')"; else echo "$label: not loaded"; fi
    done
    "$bin/halcyon" status 2>&1 | head -3 || true
    ;;
*)
    echo "usage: tools/operations.sh install | status" >&2
    exit 64
    ;;
esac
