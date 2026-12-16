"""Install and upgrade the native login bar. No side effects on import."""
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
import time


NATIVE = "io.halcyon.bar"
PREVIOUS = "homebrew.mxcl.sketchybar"
CTL = "/bin/launchctl"


class Failure(Exception):
    pass


def require(value, message):
    if not value:
        raise Failure(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def checked(path, *, directory=False, limit=1024 * 1024):
    st = path.lstat()
    valid = (stat.S_ISDIR(st.st_mode) if directory else
             stat.S_ISREG(st.st_mode) and st.st_nlink == 1 and 0 < st.st_size <= limit)
    require(valid and st.st_uid == os.getuid() and not st.st_mode & 0o022, "Unsafe file: " + path.name)
    return path


def private_dir(path):
    path.mkdir(mode=0o700, exist_ok=True)
    checked(path, directory=True)
    require(not path.stat().st_mode & 0o077, "Expected private storage: " + path.name)


def put(path, data, mode=0o600):
    if os.path.lexists(path):
        checked(path)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".bar-")
    try:
        with os.fdopen(fd, "wb") as out:
            os.fchmod(fd, mode)
            out.write(data)
            out.flush()
            os.fsync(fd)
        os.replace(tmp, path)
    finally:
        Path(tmp).unlink(missing_ok=True)


def run(*args, codes=(0,), timeout=6):
    try:
        result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as err:
        raise Failure("Could not finish " + Path(args[0]).name) from err
    require(result.returncode in codes, f"{Path(args[0]).name} {args[1]} failed ({result.returncode})")
    return result


def wait_for(condition, seconds, message):
    deadline = time.monotonic() + seconds
    while True:
        if condition():
            return
        if time.monotonic() >= deadline:
            raise Failure(message)
        time.sleep(0.25)


class Mac:
    def __init__(self):
        self.domain = f"gui/{os.getuid()}"

    def loaded(self, label):
        return run(CTL, "print", f"{self.domain}/{label}", codes=(0, 113)).returncode == 0

    def running(self, name):
        return run("/usr/bin/pgrep", "-x", "-U", str(os.getuid()), name, codes=(0, 1)).returncode == 0

    def unload(self, label):
        run(CTL, "bootout", f"{self.domain}/{label}", timeout=20)
        wait_for(lambda: not self.loaded(label), 8, "Login item did not unload")

    def load(self, path):
        run(CTL, "bootstrap", self.domain, str(path), timeout=20)

    def verify(self, binary):
        run("/usr/bin/codesign", "--verify", "--strict", str(binary))

    def preflight(self, binary):
        # No second rail reader while the active renderer still owns the connection.
        result = run(str(binary), "preflight", codes=(0, 1))
        if b"installed controls" in result.stderr:
            raise Failure("The qualified sleep control is missing or changed.")
        require(result.returncode == 0, "Could not confirm the local display configuration")

    @staticmethod
    def ready(row, writer):
        view = row.get("view") or {}
        count = view.get("panels", 0)
        connected = view.get("nativeWM") is True
        expected = min(count, 2) if connected else 0
        return (row.get("mode") == "login" and row.get("state") == "active" and
                row["checkedSecondsAgo"] <= 15 and count > 0 and count == view["confirmed"] and
                (connected or not writer) and view["banks"] == view["freshCounts"] == expected and
                not view["ownsFocus"] and not view["sleeping"] and
                view.get("displayGuard") in ("held", "normal") and view.get("draws", 0) > 0)

    def report(self, binary):
        return json.loads(run(str(binary), "status", "--json").stdout)

    def confirm(self, binary):
        def ready():
            return self.ready(self.report(binary), self.running("halcyon-wm"))
        wait_for(ready, 29, "Could not verify the panels, navigation or awake policy")
        require(not self.loaded(PREVIOUS) and not self.running("sketchybar"), "Another bar is running")

    def stop(self, binary):
        if binary and self.running("halcyon-bar"):
            with contextlib.suppress(Failure):
                run(str(binary), "stop", timeout=13)
        if self.loaded(NATIVE):
            self.unload(NATIVE)
        wait_for(lambda: not self.running("halcyon-bar"), 10, "The previous Halcyon release is still running")


class Install:
    def __init__(self, home, mac):
        self.mac = mac
        library = home / "Library"
        self.agents = library / "LaunchAgents"
        self.root = library / "Application Support" / "Halcyon" / "Bar"
        self.native = self.agents / (NATIVE + ".plist")
        self.previous = self.agents / (PREVIOUS + ".plist")

    @contextlib.contextmanager
    def exclusive(self):
        self.agents.mkdir(mode=0o700, exist_ok=True)
        checked(self.agents, directory=True)
        for path in [self.root.parent, self.root, self.root / "releases"]:
            private_dir(path)
        lock = self.root / "lock"
        with os.fdopen(os.open(lock, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600), "r+") as handle:
            try:
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as err:
                raise Failure("A bar handoff is in progress") from err
            yield

    @staticmethod
    def plist(binary):
        return plistlib.dumps(dict(Label=NATIVE, ProgramArguments=[str(binary), "login"],
                                    LimitLoadToSessionType="Aqua", RunAtLoad=True, ProcessType="Interactive",
                                    KeepAlive=dict(SuccessfulExit=False), ThrottleInterval=10))

    def installed(self):
        data = checked(self.native).read_bytes()
        job = plistlib.loads(data)
        binary = Path(job["ProgramArguments"][0])
        require(binary.name == "halcyon-bar" and binary.parent.parent == self.root / "releases"
                and re.fullmatch("[a-f0-9]{64}", binary.parent.name)
                and job == plistlib.loads(self.plist(binary)), "Unexpected login configuration")
        return binary

    def verify_binary(self, binary):
        for path in [self.root.parent, self.root, self.root / "releases", binary.parent]:
            checked(path, directory=True)
        raw = checked(binary, limit=64 << 20).read_bytes()
        require(digest(raw) == binary.parent.name, "Installed executable failed its hash check")
        self.mac.verify(binary)

    def stage(self, source):
        data = checked(source, limit=64 << 20).read_bytes()
        release = self.root / "releases" / digest(data)
        private_dir(release)
        binary = release / "halcyon-bar"
        if not os.path.lexists(binary):
            put(binary, data, 0o700)
        self.verify_binary(binary)
        self.mac.preflight(binary)
        return binary

    def enable(self, binary):
        has_native = os.path.lexists(self.native)
        require(not os.path.lexists(self.previous) and not self.mac.loaded(PREVIOUS)
                and not self.mac.running("sketchybar"), "A different bar is configured or running")
        require(has_native or not self.mac.loaded(NATIVE), "Unmanaged native login item")
        old = None
        if has_native:
            old = self.installed()
            self.verify_binary(old)
            if old == binary and self.mac.loaded(NATIVE) and self.mac.running("halcyon-bar"):
                self.mac.confirm(binary)
                return
        else:
            require(not self.mac.running("halcyon-bar"), "Stop the earlier trial with its original binary first")
        self.verify_binary(binary)
        if old:
            self.mac.stop(old)
            require(self.installed() == old, "Login item changed during upgrade")
        else:
            require(not os.path.lexists(self.native), "Conflicting login item")
        # Atomically select the verified new release. Late health or load
        # failures leave it selected for diagnosis and an explicit retry.
        put(self.native, self.plist(binary))
        self.mac.load(self.native)
        self.mac.confirm(binary)


def main(args):
    require(os.getuid() != 0 and args, "Run as the logged-in owner")
    target = Install(Path.home(), Mac())
    if args == ["status"]:
        print("Login item · " + ("Halcyon" if target.mac.loaded(NATIVE) else "not registered"))
        if target.native.exists():
            binary = target.installed()
            target.verify_binary(binary)
            print("Release · " + binary.parent.name[:12])
            print(run(str(binary), "status").stdout.decode().rstrip())
        return
    if args[0] == "control" and args[1:] in (["status"], ["status", "--json"], ["stop"], ["start"]):
        binary = target.installed()
        target.verify_binary(binary)
        if args[1:] == ["start"]:
            require(not target.mac.running("sketchybar"), "Previous bar is running")
            if not target.mac.loaded(NATIVE):
                target.mac.load(target.native)
            elif not target.mac.running("halcyon-bar"):
                run(CTL, "kickstart", f"{target.mac.domain}/{NATIVE}")
            target.mac.confirm(binary)
            args = ["control", "status"]
        os.execv(str(binary), [str(binary), *args[1:]])
    with target.exclusive():
        if len(args) == 2 and args[0] in ("prepare", "enable"):
            binary = target.stage(Path(args[1]).resolve(strict=True))
            print("Ready · " + binary.parent.name[:12], flush=True)
            if args[0] == "enable":
                target.enable(binary)
                print("Halcyon is drawing the bar and registered for this login and future logins.")
        else:
            raise Failure("Expected prepare, enable or status")


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main(sys.argv[1:])
    except (OSError, ValueError, KeyError, IndexError, TypeError, Failure, plistlib.InvalidFileException) as error:
        sys.exit("Bar handoff · " + str(error))
