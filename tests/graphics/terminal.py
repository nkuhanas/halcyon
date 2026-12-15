"""Two private, detached Neovim TUIs. No production tmux, key injection or screen capture."""
import errno
import json
import socket as sockets
import os
from pathlib import Path
import subprocess as sub
import tempfile
import time

TMUX = "/opt/homebrew/bin/tmux"
NVIM = "/opt/homebrew/bin/nvim"


def run(root):
    env = {"HOME":str(root), "TMPDIR":str(root), "PATH":"/opt/homebrew/bin:/usr/bin:/bin",
           "XDG_CONFIG_HOME":str(root/"config"), "XDG_CACHE_HOME":str(root/"cache"),
           "XDG_DATA_HOME":str(root/"data"), "XDG_STATE_HOME":str(root/"state"),
           "TERM":"xterm-256color", "LANG":"en_US.UTF-8", "SHELL":"/bin/sh"}
    socket = root/"server"
    mux = [TMUX, "-f", "/dev/null", "-S", str(socket)]
    vim = [NVIM, "-u", "NONE", "-i", "NONE", "-n", "--noplugin"]
    def command(argv):
        result = sub.run(argv, cwd=root, env=env, stdin=sub.DEVNULL, capture_output=True, timeout=3)
        if result.returncode:
            raise RuntimeError(f"fixture command exit {result.returncode}")
        return result.stdout.decode().strip()
    def tmux(*args):
        return command([*mux, *args])
    def expression(name, value):
        return command([*vim, "--headless", "--server", str(root/name), "--remote-expr", value])
    def until(test):
        end = time.monotonic()+3
        while time.monotonic() < end:
            if test():
                return
            time.sleep(.01)
        raise RuntimeError("fixture deadline")
    with sub.Popen([*mux, "-D"], stdin=sub.DEVNULL, stdout=sub.DEVNULL, stderr=sub.DEVNULL,
                   cwd=root, env=env) as server:
        try:
            until(socket.is_socket)
            tmux("set-option", "-s", "set-clipboard", "off")
            for name in ["reference", "candidate"]:
                tmux("new-session", "-d", "-s", name, "-x", "80", "-y", "24",
                     *vim, "--listen", str(root/name))
                until((root/name).is_socket)
                assert expression(name, "setline(1, 'base')") == "0"
                assert expression(name, "getline(1)") == "base"
            before = tmux("list-panes", "-a", "-F", "#{pane_id}/#{pane_pid}")
            elapsed = []
            for i in range(24):
                marker = f"revision-{i:02}"
                start = time.perf_counter_ns()
                assert expression("candidate", f"setline(1, '{marker}')") == "0"
                assert expression("candidate", "getline(1)") == marker
                # Read only the server-owned test grid. No TTY attach or simulated keys.
                until(lambda: marker in tmux("capture-pane","-p","-t","=candidate:"))
                elapsed.append(time.perf_counter_ns()-start)
                assert expression("reference","getline(1)") == "base"
            assert before == tmux("list-panes", "-a", "-F", "#{pane_id}/#{pane_pid}")
            assert tmux("list-clients") == ""
            print(json.dumps({"writes":len(elapsed),"readBackAndGrid":len(elapsed),
                              "unchangedReference":24,"attachedClients":0,
                              "p95ms":round(sorted(elapsed)[22]/1e6,4)}))
        finally:
            if socket.is_socket() and server.poll() is None:
                sub.run([*mux,"kill-server"], cwd=root, env=env, stdin=sub.DEVNULL,
                        stdout=sub.DEVNULL, stderr=sub.DEVNULL, timeout=3)
            try:
                server.wait(timeout=3)
            except sub.TimeoutExpired:
                server.terminate()
                server.wait(timeout=3)
                raise
        # tmux -D can leave the name after exiting. Confirm that it is a dead
        # socket in our private temporary directory before removing it.
        assert server.returncode == 0
        if socket.is_socket():
            with sockets.socket(sockets.AF_UNIX,sockets.SOCK_STREAM) as test:
                test.settimeout(.5)
                assert test.connect_ex(str(socket)) == errno.ECONNREFUSED
            socket.unlink()
        assert not socket.exists()
        for item in before.splitlines():
            pid = int(item.split("/")[1])
            def gone():
                try:
                    os.kill(pid,0)
                except ProcessLookupError:
                    return True
                return False
            until(gone)
        print(json.dumps({"serverExited":True,"panesRetired":2,"socketRemoved":True}))


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("run with assertions enabled")
    with tempfile.TemporaryDirectory(dir="/private/tmp", prefix="r1-terminal-") as folder:
        run(Path(folder))
