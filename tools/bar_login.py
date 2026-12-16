"""Install and upgrade the native login bar. No side effects on import."""
import contextlib
import fcntl
import json
import os
from pathlib import Path
import plistlib
import re
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from personal_release import (BAR, Failure, MacHost, checked, digest, private_dir, put,
                              require, run, shared_pin, signing_certificate, wait_for)

NATIVE = BAR
PREVIOUS = "homebrew.mxcl.sketchybar"


class Mac(MacHost):
    identifier = BAR

    def preflight(self, binary):
        # No second rail reader while the active renderer still owns the connection.
        result = run(str(binary), "preflight", codes=(0, 1))
        if b"installed controls" in result.stderr:
            raise Failure("The profile or a qualified control is missing or changed.")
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
                view.get("displayGuard") in ("held", "normal", "unmanaged") and view.get("draws", 0) > 0)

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

    def verify_binary(self, binary, *, migrating=False, pending_pin=None):
        for path in [self.root.parent, self.root, self.root / "releases", binary.parent]:
            checked(path, directory=True)
        raw = checked(binary, limit=64 << 20).read_bytes()
        require(digest(raw) == binary.parent.name, "Installed executable failed its hash check")
        self.mac.verify(binary)
        receipt = binary.parent / "release.json"
        pin = shared_pin(self.root.parent) or pending_pin
        if os.path.lexists(receipt):
            record = json.loads(checked(receipt).read_bytes())
            require(pin and isinstance(record, dict) and record.get("signer") == pin and
                    record.get("installed") == binary.parent.name and record.get("identifier") == BAR and
                    re.fullmatch("[0-9a-f]{64}", record.get("source", "")), "Invalid signed bar release")
            self.mac.check_signer(binary, pin)
            return record
        # A verified old release may only be retired during explicit enrollment.
        require(not pin or migrating, "Bar enrollment incomplete. Run tools/apps.sh update bar.")
        return None

    def stage(self, source, *, pending_pin=None):
        data = checked(source, limit=64 << 20).read_bytes()
        self.mac.verify(source)
        pin = shared_pin(self.root.parent) or pending_pin
        original = digest(data)
        if os.path.lexists(self.native):
            current = self.installed()
            record = self.verify_binary(current, migrating=True)
            if record and record["source"] == original:
                self.mac.preflight(current)
                return current
        if pin:
            # Sign a private copy. Never mutate SwiftPM's build output or a
            # running image. Address releases by their installed bytes.
            certificate = signing_certificate(self.mac, pin)
            with tempfile.TemporaryDirectory(dir=self.root) as folder:
                staged = Path(folder) / "halcyon-bar"
                put(staged, data, 0o700)
                self.mac.sign(staged, certificate)
                self.mac.check_signer(staged, pin)
                data = checked(staged, limit=64 << 20).read_bytes()
        release = self.root / "releases" / digest(data)
        private_dir(release)
        binary = release / "halcyon-bar"
        if not os.path.lexists(binary):
            put(binary, data, 0o700)
        if pin:
            receipt = {"identifier": BAR, "source": original, "installed": digest(data), "signer": pin}
            # This also handles interruption after writing the executable.
            require(digest(checked(binary, limit=64 << 20).read_bytes()) == receipt["installed"],
                    "Conflicting bar release")
            put(release / "release.json", json.dumps(receipt, sort_keys=True).encode())
        self.verify_binary(binary, pending_pin=pending_pin)
        self.mac.preflight(binary)
        return binary

    def repair(self):
        binary = self.installed()
        self.verify_binary(binary)
        require(not self.mac.running("sketchybar"), "Previous bar is running")
        if not self.mac.loaded(NATIVE):
            require(not self.mac.running("halcyon-bar"), "Unmanaged native bar")
            self.mac.load(self.native)
        elif not self.mac.running("halcyon-bar"):
            self.mac.start(NATIVE)
        self.mac.confirm(binary)

    def enable(self, binary):
        has_native = os.path.lexists(self.native)
        require(not os.path.lexists(self.previous) and not self.mac.loaded(PREVIOUS)
                and not self.mac.running("sketchybar"), "A different bar is configured or running")
        require(has_native or not self.mac.loaded(NATIVE), "Unmanaged native login item")
        old = None
        if has_native:
            old = self.installed()
            self.verify_binary(old, migrating=old != binary)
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
            with target.exclusive():
                target.repair()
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
