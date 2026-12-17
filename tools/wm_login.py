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

sys.path.insert(0, str(Path(__file__).resolve().parent))
from desktop_profiles import revision
from personal_release import (CTL, WM, Failure, MacHost, checked, digest, private_dir, put,
                              require, run, shared_pin, signing_certificate, wait_for)

LABEL = WM
CHECK = LABEL + ".preflight"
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


def job(binary, *, probe=False):
    args = [str(binary), "login-check" if probe else "login"]
    # One launch per login. A crash waits for explicit owner relaunch.
    return plistlib.dumps({
        "Label": CHECK if probe else LABEL, "LimitLoadToSessionType": "Aqua",
        "ProcessType": "Interactive", "ProgramArguments": args, "RunAtLoad": True,
        "ExitTimeOut": 15, "Umask": 0o077,
    })


def routes_ready(login):
    count = login.get("shortcuts")
    # A pre-profile binary's active flag includes its original count check.
    return (type(count) is int and 1 <= count <= 64
            and login.get("expectedShortcuts", count if "profileRevision" not in login else None) == count)


def waiting_for_topology(state):
    # An armed lease or a healthy process is never a repair target. A
    # launchctl kickstart alone has no effect on a running, waiting guard.
    login = state.get("login") or {}
    return (state.get("state") == "dormant" and state.get("active") is False
            and state.get("held") is False and state.get("incumbent") == "absent"
            and login.get("phase") == "waiting" and login.get("problem") == "topology"
            and login.get("shortcuts") == 0 and type(login.get("rebinds")) is int and login["rebinds"] >= 3)


class SessionBusy(Failure):
    """The login context is temporarily unsafe. The signing and AX gates still apply."""


class Host(MacHost):
    identifier = WM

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
                    if code == os.EX_TEMPFAIL:
                        raise SessionBusy("Login check needs an unlocked local app with keys and buttons released.")
                    require(code != 77, "The login job lacks Accessibility. Check Halcyon WM under System Settings "
                            "→ Privacy & Security → Accessibility and check tools/wm.sh login-status. "
                            "Keep the existing grant for same-certificate updates. Only for a changed identity, "
                            "remove the old Halcyon WM row with − and add ~/Applications/Halcyon WM.app with +. "
                            "Enable it and run tools/wm.sh login-check again.")
                    require(code == 0, "Login check did not pass. Check unlocked desktop, local focus and startup hook.")
                    return
                time.sleep(.15)
            raise Failure("The login check did not finish")
        finally:
            if self.loaded(CHECK):
                self.unload(CHECK)

    def status(self, binary):
        return self.report(binary)

    def check_profile(self, binary, root):
        selected = revision(root)
        require(selected, "Select a private profile first with tools/apps.sh profile install")
        result = run(str(binary), "profile-check", codes=(0, 1))
        require(result.returncode == 0 and result.stdout.strip() == selected.encode("ascii"),
                "The new WM could not load the selected profile. Existing writer unchanged.")

    def stage(self, binary):
        self.verify(binary)
        run(str(binary), "rehearse", timeout=15)

    def active(self, binary, bar):
        row = self.status(binary)
        if not row.get("active") or row["incumbent"] != "absent":
            return False
        login = row["login"]
        report = self.report(bar)
        view = report.get("view") or {}
        count = view.get("panels", 0)
        return (routes_ready(login) and login["screens"] == count and (login["independent"] or login["imported"] > 0)
                and report.get("mode") == "login" and report.get("state") == "active"
                and report["checkedSecondsAgo"] <= 12 and view.get("nativeWM") is True
                and count == view["confirmed"] == view["freshCounts"] == view["banks"] and
                not view["ownsFocus"] and not view["sleeping"])

    def start(self):
        super().start(LABEL)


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
        shared = shared_pin(self.root.parent)
        require(shared is None or record.get("signer") == shared, "WM does not match the suite signing pin")
        if "signer" in record:
            self.host.check_signer(self.app, record["signer"])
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
        if pin := shared_pin(self.root.parent):
            # The common certificate alone cannot stand in for the other app.
            from bar_login import Mac as BarHost
            BarHost().check_signer(file, pin)
        return file

    def current(self):
        if not os.path.lexists(self.agent):
            require(not self.host.loaded(LABEL), "An unmanaged WM job is loaded")
            return None
        data = checked(self.agent).read_bytes()
        if data == job(self.binary):
            return "native"
        raise Failure("Refusing to replace a different login item")

    def prepare(self, source, *, local_signing=False, update=False):
        current = self.current()
        if update:
            require(current == "native" and "signer" in self.verify(),
                    "In-place updates require an installed, certificate-signed Halcyon WM")
        self.host.verify(source)
        data = checked(source, limit=MAX_BINARY).read_bytes()
        fresh = digest(data)
        prior = None
        if os.path.lexists(self.app):
            existing = self.verify()
            prior = existing.get("signer")
            if existing["source"] == fresh and (prior or not local_signing):
                return
            state = self.host.status(self.binary)
            if update:
                require(state["incumbent"] == "absent", "Another WM is present")
            else:
                require(not state.get("active") and not state.get("held") and
                        state["state"] in ("clean", "dormant", "armed", "preparing"),
                        "The current native writer still owns the desktop. Use tools/wm.sh update")
        else:
            require(not os.path.lexists(self.manifest), "Missing installed app")
        pin = prior or shared_pin(self.root.parent)
        certificate = signing_certificate(self.host, pin) if pin else (
            self.host.certificate() if local_signing else None)
        require(not local_signing or certificate, "Missing local signing certificate")
        with tempfile.TemporaryDirectory(dir=self.app.parent, prefix=".halcyon-") as folder:
            folder = Path(folder)
            staged = folder / self.app.name
            (staged / BINARY).parent.mkdir(mode=0o700, parents=True)
            put(staged / BINARY, data, 0o700)
            put(staged / "Contents/Info.plist", info())
            self.host.sign(staged, certificate)
            self.host.verify(staged)
            evidence = {"source": fresh, "installed": digest((staged / BINARY).read_bytes())}
            if certificate:
                evidence["signer"] = digest(certificate)
                self.host.check_signer(staged, evidence["signer"])
            self.host.check_profile(staged / BINARY, self.root.parent)
            previous = checked(self.manifest).read_bytes() if self.manifest.exists() else None
            old = folder / "prior.app"
            if previous:
                if current == "native" and self.host.loaded(LABEL):
                    # A stopped job still caches the old executable. Do not
                    # boot it out until the replacement signature verifies.
                    status = self.host.status(self.binary)
                    if update:
                        require(status["incumbent"] == "absent", "Another WM became active")
                        if status.get("active") or status.get("held"):
                            self.check_refresh()
                    else:
                        require(not status.get("held") and not status.get("active"), "WM became active")
                    self.host.unload(LABEL)
                    wait_for(lambda: not self.host.status(self.binary).get("held"), 10,
                             "The retiring native session still holds its writer lock")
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
        state = self.host.status(self.binary)
        require(not state.get("held") and not state.get("active"), "Handoff already in progress")
        self._check_login()

    def check_refresh(self):
        # The candidate has already been signed and checked. Probe the
        # current login context while the existing shortcuts still work.
        self._check_login()
        status = self.host.status(self.binary)
        require(status.get("active") and status.get("held") and status["incumbent"] == "absent",
                "WM ownership changed during preflight. Update deferred.")

    def _check_login(self):
        with tempfile.TemporaryDirectory(dir=self.root, prefix="preflight-") as folder:
            path = Path(folder) / "check.plist"
            put(path, job(self.binary, probe=True))
            self.host.probe(path)

    def enable(self, *, relaunch=False):
        self.verify()
        old = self.current()
        if relaunch:
            require(old == "native", "Halcyon WM is not installed as the login manager")
        bar = self.bar()
        loaded = self.host.loaded(LABEL)
        state = self.host.status(self.binary)
        if state.get("held") or state.get("active"):
            require(old == "native" and loaded, "Another WM session is in progress")
        else:
            try:
                self.probe()
            except SessionBusy:
                # A key press, lock or Moonlight activation can race the
                # handoff. Keep an existing native registration supervised.
                # The controller will wait for eligibility before arming.
                # No such exception for first install, migration, or AX denial.
                if not (relaunch and old == "native" and state["incumbent"] == "absent"):
                    raise
            if relaunch and loaded and waiting_for_topology(state):
                # The independent login-context probe passed on the current
                # displays. Recheck under the installer lock after that slow
                # probe. A returning writer wins and keeps its session.
                current = self.host.status(self.binary)
                if waiting_for_topology(current):
                    self.host.unload(LABEL)
                    wait_for(lambda: not self.host.loaded(LABEL)
                             and not self.host.status(self.binary).get("held"), 10,
                             "The previous guardian has not released the desktop")
                    loaded = False
                elif current.get("held") or current.get("active"):
                    wait_for(lambda: self.host.active(self.binary, bar), 24,
                             "Native writer returned during repair. Check tools/wm.sh status")
                    return
                else:
                    raise Failure("WM state changed during repair. Check tools/wm.sh status")
            if state["incumbent"] == "enabled":
                self.host.stage(self.binary)
            if state["incumbent"] != "absent" and self.conf.exists():
                lines = checked(self.conf.resolve()).read_text().splitlines()
                require([x for x in lines if x.startswith("start-at-login")] == ["start-at-login = false"],
                        "Disable incumbent autostart in the managed dotfiles before enabling the login WM")
            if old is None:
                put(self.agent, job(self.binary))
            if loaded:
                self.host.start()
            else:
                self.host.load(self.agent)
        # Rail verification is an independent health check. Never unload a
        # working writer or install a different WM if confirmation is late.
        wait_for(lambda: self.host.active(self.binary, bar), 24,
                 "No confirmation yet. Native login remains selected. Check tools/wm.sh status")


def main(args):
    target = Install(Path.home(), Host())
    with target.lock():
        if len(args) >= 2 and args[0] == "prepare" and args[2:] in ([], ["--local-signing"]):
            target.prepare(Path(args[1]), local_signing=len(args) == 3)
            print("Prepared · ~/Applications/Halcyon WM.app")
        elif len(args) == 2 and args[0] == "update":
            target.prepare(Path(args[1]), update=True)
            target.enable(relaunch=True)
            print("Halcyon WM updated · native bar connected")
        elif args == ["login-check"]:
            target.probe()
            print("PASS · independent Accessibility and cold desktop check. No takeover.")
        elif args in (["enable"], ["relaunch"]):
            target.enable(relaunch=args == ["relaunch"])
            print("Halcyon WM active · native bar connected · default at login")
        elif args == ["login-status"]:
            print("Login selection · " + (target.current() or "unmanaged"))
            if target.manifest.exists():
                release = target.verify()
                print("Installed release · " + release["installed"][:12])
                print("Signing · " + ("pinned local certificate" if "signer" in release else "ad hoc"))
        else:
            raise Failure("Invalid WM login command")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (Failure, OSError, ValueError, KeyError, IndexError, TypeError) as error:
        print("WM login · " + str(error), file=sys.stderr)
        sys.exit(1)
