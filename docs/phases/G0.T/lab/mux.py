"""Opt-in isolated tmux lifecycle, never uses the configured or default socket."""

import errno
import json
import socket as local
from pathlib import Path
import shutil
import subprocess
import tempfile
import time


# The daemon is started twice on the same otherwise-unused pathname.
# No attach to existing servers, owner environment, config, history or remote access.
def exercise():
    binary = shutil.which("tmux")
    if not binary:
        raise ValueError("tmux unavailable")
    with tempfile.TemporaryDirectory(prefix="gt.", dir="/tmp") as scratch:
        socket = Path(scratch, "test.sock")
        env = dict(
            HOME=scratch,
            TMUX_TMPDIR=scratch,
            PATH="/usr/bin:/bin",
            SHELL="/bin/sh",
            LANG="en_US.UTF-8",
            TERM="xterm-256color",
        )
        prefix = [binary, "-S", str(socket), "-f", "/dev/null"]

        def client(*args, data=b""):
            proc = subprocess.run(
                [*prefix, *args],
                input=data,
                cwd=scratch,
                env=env,
                capture_output=True,
                timeout=4,
                check=True,
            )
            return proc.stdout.decode("utf-8")

        def inventory():
            return client(
                "list-panes",
                "-a",
                "-F",
                "#{session_id}/#{window_id}/#{pane_id}/#{pane_width}/#{pane_height}",
            ).strip()

        elapsed = []
        previous = None
        reused = respawned = 0
        for epoch in (1, 2):
            if socket.exists():
                raise ValueError("private fixture socket still present")
            client("new-session", "-d", "-s", "fixture", "-x", "112", "-y", "36", "/bin/sleep", "45")
            try:
                first = inventory()
                if not first.endswith("/112/36"):
                    raise ValueError("terminal geometry")
                reused += first == previous
                previous = first
                for i in range(5):
                    start = time.perf_counter_ns()
                    output = client(
                        "-C",
                        "attach-session",
                        "-t",
                        "=fixture",
                        "-f",
                        "read-only,ignore-size,no-output",
                        data=b"list-panes -F '#{session_id}/#{window_id}/#{pane_id}/#{pane_width}/#{pane_height}'\ndetach-client\n",
                    )
                    elapsed.append(time.perf_counter_ns() - start)
                    if (
                        "%error" in output
                        or "%output " in output
                        or "%begin " not in output
                        or "%end " not in output
                        or first not in output
                        or first != inventory()
                    ):
                        raise ValueError("control framing, identity or size drift")
                target = first.split("/")[2]
                before = client("display-message", "-p", "-t", target, "#{pane_pid}")
                client("respawn-pane", "-k", "-t", target, "/bin/sleep", "45")
                after = client("display-message", "-p", "-t", target, "#{pane_pid}")
                if before == after or first != inventory():
                    raise ValueError("pane respawn mismatch")
                respawned += 1
                client("new-window", "-d", "-t", "fixture:", "/bin/sleep", "45")
                client("kill-pane", "-t", first.split("/")[2])
                if first.split("/")[2] in {x.split("/")[2] for x in inventory().splitlines()}:
                    raise ValueError("dead pane still matched")
            finally:
                client("kill-server")
                for _ in range(100):
                    # On this build a stopped daemon can leave a stale socket pathname.
                    if not socket.exists():
                        break
                    with local.socket(local.AF_UNIX) as probe:
                        probe.settimeout(0.25)
                        status = probe.connect_ex(str(socket))
                    if status in (errno.ENOENT, errno.ECONNREFUSED):
                        if socket.is_socket():
                            socket.unlink()
                        break
                    time.sleep(0.01)
                else:
                    raise ValueError("private server still accepts connections")
        return dict(
            variant="mux",
            tier=0,
            trial=0,
            serverEpochs=2,
            identityReused=reused,
            respawned=respawned,
            connections=len(elapsed),
            unchanged=len(elapsed),
            controlNs=sorted(elapsed),
        )


if __name__ == "__main__":
    print(json.dumps(exercise()))
