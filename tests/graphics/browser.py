"""Offline Chromium subtest. Only a pinned test shell, blank targets and anonymous pipes."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import tempfile
import time

TOOL = "chrome-headless-shell"
ARCHIVE = "ecc6d4de24a3b0319fd1c6b7c284d05c6798ce4649c4b74a7d657fd6ad1b4c3b"
# Test-only data. The caller cannot supply a profile, page, expression or debugging endpoint.
MOUNT = """(() => {
  const title = document.createElement('h1');
  title.textContent = "Synthetic chart";
  const chart = document.createElement('canvas');
  chart.width=120; chart.height=50;
  const ctx = chart.getContext('2d', {willReadFrequently:true});
  document.body.replaceChildren(title,chart);
  let revision=0;
  window.inspectChart = () => [revision, title.textContent, ...ctx.getImageData(8,8,1,1).data];
  window.setChart = n => {
    revision = n;
    title.textContent = "Revision " + n;
    ctx.fillStyle = 'rgb('+n+',80,90)';
    ctx.fillRect(0,0,120,50);
    return window.inspectChart();
  };
  return window.setChart(0);
})()"""


class Connection:
    def __init__(self, binary, directory):
        env = {"HOME":str(directory), "TMPDIR":str(directory), "LANG":"en_US.UTF-8", "PATH":"/usr/bin:/bin"}
        args = [str(binary), "--remote-debugging-pipe", f"--user-data-dir={directory}/profile",
                "--no-first-run", "--disable-background-networking", "--disable-component-update",
                "--disable-sync", "--use-mock-keychain", "about:blank"]
        self.sequence = 0
        self.inbox = b""
        r, self.write = os.pipe()
        self.read, w = os.pipe()
        # Duplicate away from the fixed child fd numbers before assigning pipe ends.
        src = fcntl.fcntl(r, fcntl.F_DUPFD_CLOEXEC, 10)
        dst = fcntl.fcntl(w, fcntl.F_DUPFD_CLOEXEC, 10)
        actions = [(os.POSIX_SPAWN_DUP2, src, 3), (os.POSIX_SPAWN_DUP2, dst, 4),
                   (os.POSIX_SPAWN_OPEN, 0, os.devnull, os.O_RDONLY, 0),
                   (os.POSIX_SPAWN_OPEN, 1, os.devnull, os.O_WRONLY, 0),
                   (os.POSIX_SPAWN_OPEN, 2, os.devnull, os.O_WRONLY, 0)]
        self.pid = os.posix_spawn(str(binary), args, env, file_actions=actions, setpgroup=0)
        for fd in (r, w, src, dst):
            os.close(fd)

    def call(self, method, params=None, target=None):
        self.sequence += 1
        command = {"id":self.sequence, "method":method, "params":params or {}}
        if target is not None:
            command["sessionId"] = target
        data = json.dumps(command).encode()+b"\0"
        if os.write(self.write,data) != len(data):
            raise RuntimeError("short pipe write")
        limit = time.monotonic()+6
        while time.monotonic() < limit:
            while b"\0" in self.inbox:
                record,self.inbox = self.inbox.split(b"\0",1)
                event = json.loads(record)
                if event.get("id") == self.sequence:
                    if "error" in event:
                        raise RuntimeError(f"test RPC rejected at {method}")
                    return event["result"]
            if not select.select([self.read], [], [], max(0,limit-time.monotonic()))[0]:
                break
            block = os.read(self.read,16384)
            if not block or len(self.inbox) > 262144:
                raise RuntimeError("test pipe closed or oversized")
            self.inbox += block
        raise TimeoutError(method)

    def fresh(self):
        page = self.call("Target.createTarget",{"url":"about:blank"})["targetId"]
        return self.call("Target.attachToTarget",{"targetId":page,"flatten":True})["sessionId"]

    def inspect(self, target, expression):
        result = self.call("Runtime.evaluate",{"expression":expression,"returnByValue":True},target)
        assert "exceptionDetails" not in result
        return result["result"]["value"]

    def close(self):
        try:
            self.call("Browser.close")
        finally:
            os.close(self.read)
            os.close(self.write)
            until = time.monotonic()+4
            while time.monotonic() < until:
                pid, status = os.waitpid(self.pid,os.WNOHANG)
                if pid == self.pid:
                    if status:
                        raise RuntimeError("test shell exited abnormally")
                    return_status = "reaped"
                    break
                time.sleep(.02)
            else:
                os.killpg(self.pid,signal.SIGKILL)
                os.waitpid(self.pid,0)
                raise RuntimeError("test shell shutdown deadline")
            assert return_status == "reaped"


def run(archive):
    assert hashlib.sha256(archive.read_bytes()).hexdigest() == ARCHIVE
    with tempfile.TemporaryDirectory(dir="/private/tmp",prefix="r1-browser-") as folder:
        directory = Path(folder)
        subprocess.run(["/usr/bin/ditto","-x","-k", archive, directory],check=True,timeout=30)
        binary = directory/"chrome-headless-shell-mac-arm64"/TOOL
        subprocess.run(["/usr/bin/codesign","--verify","--strict",binary],check=True,timeout=10)
        host = Connection(binary, directory)
        elapsed = []
        try:
            product = host.call("Browser.getVersion")["product"]
            assert product.endswith("159.0.8154.59")
            a,b = host.fresh(),host.fresh()
            assert a != b
            initial = [0,"Revision 0",0,80,90,255]
            for page in (a,b):
                assert host.inspect(page,MOUNT) == initial
            for i in range(1,33):
                start = time.perf_counter_ns()
                target = [i,f"Revision {i}",i,80,90,255]
                assert host.inspect(a,f"window.setChart({i})") == target
                assert host.inspect(a,"window.inspectChart()") == target
                elapsed.append(time.perf_counter_ns()-start)
                assert host.inspect(b,"window.inspectChart()") == initial
            assert not (directory/"profile"/"DevToolsActivePort").exists()
        finally:
            host.close()
        print(json.dumps({"updates":len(elapsed),"verified":32,"referenceUnchanged":32,
                          "targets":2,"transport":"pipe","p95ms":round(sorted(elapsed)[30]/1e6,4)}))


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("assertions required")
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    run(parser.parse_args().archive.resolve())
