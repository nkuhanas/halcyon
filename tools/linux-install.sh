# Runs on the Linux machine, sent by tools/linux.sh. $1: version. Standard input: a tar of halcyon and halcyond.
set -eu
version="${1:?a version is required}"
lib="${HOME:?}/.local/lib/halcyon"
bin="$HOME/.local/bin"
units="$HOME/.config/systemd/user"
[ "$(uname -m)" = x86_64 ] || { echo "this build is for x86_64" >&2; exit 1; }
for tool in git tmux systemctl; do command -v $tool >/dev/null || { echo "$tool is missing" >&2; exit 1; }; done
for name in halcyon halcyond hal; do
    if [ -e "$bin/$name" ] && [ ! -L "$bin/$name" ]; then echo "$bin/$name exists and is not Halcyon's link; leaving it" >&2; exit 1; fi
done
mkdir -p "$lib" "$bin" "$units"
if [ ! -d "$lib/$version" ]; then
    stage="$(mktemp -d "$lib/.stage.XXXXXX")"
    tar -xf - -C "$stage"
    # Runs before anything is switched, so a build this machine cannot load changes nothing.
    "$stage/halcyond" version || { rm -rf "${stage:?}"; exit 1; }
    chmod 755 "$stage"
    mv -T "$stage" "$lib/$version"
fi
ln -sfn "$version" "$lib/current.new"
mv -T "$lib/current.new" "$lib/current"
ln -sfn "$lib/current/halcyon" "$bin/halcyon"
ln -sfn "$lib/current/halcyond" "$bin/halcyond"
ln -sfn "$lib/current/halcyon" "$bin/hal"
conf="$("$bin/halcyond" tmux-conf)"
# KillMode=process: a restarted halcyond finds its jobs still running.
cat > "$units/halcyond.service" <<UNIT
[Unit]
Description=Halcyon operations daemon

[Service]
ExecStart=%h/.local/bin/halcyond serve
Restart=always
RestartSec=2
KillMode=process

[Install]
WantedBy=default.target
UNIT
cat > "$units/halcyon-tmux.service" <<UNIT
[Unit]
Description=Terminals of Halcyon sessions

[Service]
ExecStart=$(command -v tmux) -L halcyon -f "$conf" -D
Restart=always
RestartSec=2

[Install]
WantedBy=default.target
UNIT
systemctl --user daemon-reload
systemctl --user enable --quiet halcyond.service halcyon-tmux.service
systemctl --user restart halcyond.service
systemctl --user start halcyon-tmux.service
for _ in 1 2 3 4 5 6 7 8 9 10; do "$bin/halcyon" status >/dev/null 2>&1 && break; sleep 0.5; done
"$bin/halcyon" status | head -3
echo "installed $version"
command -v fzf >/dev/null || [ -x "$bin/fzf" ] || echo "fzf is missing: hal cannot show its lists without it"
[ "$(loginctl show-user "$(id -un)" --property=Linger --value 2>/dev/null)" = yes ] \
    || echo "sessions stop when you log out: run 'sudo loginctl enable-linger $(id -un)' once"
