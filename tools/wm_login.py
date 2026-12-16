"""Explicit per-user native WM installation. Importing this module never runs a command."""
import contextlib
import fcntl
import json
import os
from pathlib import Path
import plistlib
import re
import sys
import tempfile
import time

# Use the same strict user-file, atomic publication and launchd checks as the bar.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from bar_login import Failure, Mac, checked, digest, private_dir, put, require, run, wait_for, CTL

LABEL = "io.halcyon.wm"
CHECK = LABEL + ".preflight"
VENDOR = "/Applications/AeroSpace.app"
MAX_BINARY = 32 * 1024 * 1024
BINARY = "Contents/MacOS/halcyon-wm"


def info():
    return plistlib.dumps({
        "CFBundleName": "Halcyon WM", "CFBundleDisplayName": "Halcyon WM",
        "CFBundleExecutable": "halcyon-wm", "CFBundleIdentifier": LABEL,
        "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "1", "LSMinimumSystemVersion": "26.0",
        "LSUIElement": True, "NSHighResolutionCapable": True,
    })


def job(binary, *, probe=False, backup=False):
    require(not (probe and backup), "Invalid job")
    args = ["/usr/bin/open", "-gj", VENDOR] if backup else [str(binary), "login-check" if probe else "login"]
    # One launch per login, no respawn after a stop or an automatic recovery.
    return plistlib.dumps({
        "Label": CHECK if probe else LABEL, "LimitLoadToSessionType": "Aqua",
        "ProcessType": "Interactive", "ProgramArguments": args, "RunAtLoad": True,
        "ExitTimeOut": 15, "Umask": 0o077,
    })


class Host(Mac):
    def sign(self, path):
        run("/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none",
            "--identifier", LABEL, str(path))

    def probe(self, path):
        require(not self.loaded(CHECK), "A login check is already running")
        self.load(path)
        try:
            deadline = time.monotonic() + 18
            while time.monotonic() < deadline:
                result = run(CTL, "print", self.domain + "/" + CHECK).stdout
                match = re.search(rb"(?m)^\s*last exit code = (\d+)(?:: [A-Z_]+)?$", result)
                if match:
                    code = int(match[1])
                    require(code != 77, "Halcyon WM.app needs Accessibility. After a local build changes, "
                            "remove the old Halcyon WM row with − and re-add ~/Applications/Halcyon WM.app "
                            "with + in System Settings → Privacy & Security → Accessibility. Enable it, "
                            "then run tools/wm.sh login-check again.")
                    require(code == 0, "Login check did not pass. Check unlocked desktop, local focus and startup hook.")
                    return
                time.sleep(.15)
            raise Failure("The login check did not finish")
        finally:
            if self.loaded(CHECK):
                self.unload(CHECK)

    def status(self, binary):
        return json.loads(run(str(binary), "status", "--json").stdout)

    def stage(self, binary):
        self.verify(binary)
        run(str(binary), "rehearse", timeout=15)

    def active(self, binary, bar):
        row = self.status(binary)
        if not row.get("active") or row["incumbent"] != "disabled":
            return False
        login = row["login"]
        report = self.report(bar)
        view = report.get("view") or {}
        count = view.get("panels", 0)
        return (login["shortcuts"] == 56 and login["screens"] == count and login["imported"] > 0
                and report.get("mode") == "login" and report.get("state") == "active"
                and report["checkedSecondsAgo"] <= 12 and view.get("nativeWM") is True
                and count == view["confirmed"] == view["freshCounts"] == view["banks"] and
                not view["ownsFocus"] and not view["sleeping"])

    def restore(self, binary):
        run(str(binary), "restore", timeout=24)


class Install:
    def __init__(self, home, host):
        self.home = home
        self.host = host
        self.app = home / "Applications/Halcyon WM.app"
        self.binary = self.app / BINARY
        self.root = home / "Library/Application Support/Halcyon/WindowManager"
        self.manifest = self.root / "installation.json"
        self.agents = home / "Library/LaunchAgents"
        self.agent = self.agents / (LABEL + ".plist")
        self.conf = home / ".config/aerospace/aerospace.toml"

    @contextlib.contextmanager
    def lock(self):
        checked(self.agents, directory=True)
        checked(self.app.parent, directory=True)
        private_dir(self.root.parent)
        private_dir(self.root)
        fd = os.open(self.root / "lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
        try:
            require(os.fstat(fd).st_uid == os.getuid() and os.fstat(fd).st_nlink == 1, "Unsafe lock")
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as error:
                raise Failure("Another WM installation is in progress") from error
            yield
        finally:
            os.close(fd)

    def verify(self):
        for part in (self.app, self.app / "Contents", self.binary.parent):
            checked(part, directory=True)
        require(checked(self.app / "Contents/Info.plist").read_bytes() == info(), "Unexpected app identity")
        record = json.loads(checked(self.manifest).read_bytes())
        require(digest(checked(self.binary, limit=MAX_BINARY).read_bytes()) == record["installed"],
                "Installed WM differs from the sealed release")
        self.host.verify(self.app)
        return record

    def bar(self):
        config = plistlib.loads(checked(self.agents / "io.halcyon.bar.plist").read_bytes())
        binary, command = config["ProgramArguments"]
        file = Path(binary)
        require(file.name == "halcyon-bar" and command == "login"
                and file.parent.parent == self.root.parent / "Bar/releases"
                and digest(checked(file, limit=MAX_BINARY).read_bytes()) == file.parent.name,
                "Login bar is not a verified release")
        self.host.verify(file)
        return file

    def current(self):
        if not os.path.lexists(self.agent):
            require(not self.host.loaded(LABEL), "An unmanaged WM job is loaded")
            return None
        data = checked(self.agent).read_bytes()
        for mode in ["native", "backup"]:
            if data == job(self.binary, backup=mode == "backup"):
                return mode
        raise Failure("Refusing to replace a different login item")

    def prepare(self, source):
        current = self.current()
        self.host.verify(source)
        data = checked(source, limit=MAX_BINARY).read_bytes()
        fresh = digest(data)
        if os.path.lexists(self.app):
            existing = self.verify()
            if existing["source"] == fresh:
                return
            require(current != "native" and self.host.status(self.binary)["state"] == "clean",
                    "Return WM ownership before changing a running or configured release")
        else:
            require(not os.path.lexists(self.manifest), "Missing installed app")
        with tempfile.TemporaryDirectory(dir=self.app.parent, prefix=".halcyon-") as folder:
            folder = Path(folder)
            staged = folder / self.app.name
            (staged / BINARY).parent.mkdir(mode=0o700, parents=True)
            put(staged / BINARY, data, 0o700)
            put(staged / "Contents/Info.plist", info())
            self.host.sign(staged)
            self.host.verify(staged)
            evidence = {"source": fresh, "installed": digest((staged / BINARY).read_bytes())}
            previous = checked(self.manifest).read_bytes() if self.manifest.exists() else None
            old = folder / "prior.app"
            if previous:
                os.rename(self.app, old)
            try:
                os.rename(staged, self.app)
                put(self.manifest, json.dumps(evidence, sort_keys=True).encode())
                self.verify()
            except BaseException:
                if self.app.exists():
                    os.rename(self.app, folder / "incomplete.app")
                if previous:
                    os.rename(old, self.app)
                    put(self.manifest, previous)
                else:
                    self.manifest.unlink(missing_ok=True)
                raise

    def probe(self):
        self.verify()
        require(self.host.status(self.binary)["state"] == "clean", "Handoff already in progress")
        with tempfile.TemporaryDirectory(dir=self.root, prefix="preflight-") as folder:
            path = Path(folder) / "check.plist"
            put(path, job(self.binary, probe=True))
            self.host.probe(path)

    def enable(self):
        self.verify()
        old = self.current()
        bar = self.bar()
        if old == "native" and self.host.loaded(LABEL) and self.host.active(self.binary, bar):
            return
        self.probe()
        self.host.stage(self.binary)
        config = checked(self.conf.resolve()).read_text().splitlines()
        require([x for x in config if x.startswith("start-at-login")] == ["start-at-login = false"],
                "Disable incumbent autostart in the managed dotfiles before enabling the login WM")
        if self.host.loaded(LABEL):
            self.host.unload(LABEL)
        try:
            put(self.agent, job(self.binary))
            self.host.load(self.agent)
            wait_for(lambda: self.host.active(self.binary, bar), 24, "WM or native bar did not confirm the handoff")
        except BaseException:
            # Leaving a working writer takes priority over housekeeping.
            self.rollback()
            raise

    def rollback(self):
        self.verify()
        old = self.current()
        require(old is not None, "No managed WM login item")
        state = self.host.status(self.binary)
        if old == "native" and state["state"] != "clean":
            self.host.restore(self.binary)
        if old == "native" and self.host.loaded(LABEL):
            self.host.unload(LABEL)
        put(self.agent, job(self.binary, backup=True))
        if not self.host.loaded(LABEL):
            self.host.load(self.agent)
        wait_for(lambda: self.host.status(self.binary)["incumbent"] == "enabled", 15,
                 "Verify the manual AeroSpace launch before continuing")


def main(args):
    target = Install(Path.home(), Host())
    with target.lock():
        if len(args) == 2 and args[0] == "prepare":
            target.prepare(Path(args[1]))
            print("Prepared · ~/Applications/Halcyon WM.app")
        elif args == ["login-check"]:
            target.probe()
            print("PASS · independent Accessibility and cold desktop check. No takeover.")
        elif args == ["enable"]:
            target.enable()
            print("Halcyon WM active · native bar connected · default at login")
        elif args == ["rollback"]:
            target.rollback()
            print("AeroSpace enabled · restored as the login manager")
        elif args == ["login-status"]:
            print("Login selection · " + (target.current() or "unmanaged"))
            if target.manifest.exists():
                print("Installed release · " + target.verify()["installed"][:12])
        else:
            raise Failure("Invalid WM login command")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (Failure, OSError, ValueError, KeyError, IndexError, TypeError) as error:
        print("WM login · " + str(error), file=sys.stderr)
        sys.exit(1)
