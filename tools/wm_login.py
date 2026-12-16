"""Explicit per-user native WM installation. Importing this module never runs a command."""
import base64
import contextlib
import hashlib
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
MAX_BINARY = 32 * 1024 * 1024
BINARY = "Contents/MacOS/halcyon-wm"
LOCAL = "Halcyon WM Local Development"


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


class Host(Mac):
    @property
    def login_keychain(self):
        return str(Path.home() / "Library/Keychains/login.keychain-db")

    def certificate(self):
        # Look up only the public certificate on explicit opt-in or upgrade.
        # A name can identify a candidate, never a replacement signer.
        data = run("/usr/bin/security", "find-certificate", "-a", "-p", "-c", LOCAL,
                   self.login_keychain).stdout
        match = re.fullmatch(rb"\s*-----BEGIN CERTIFICATE-----\s+([A-Za-z0-9+/=\r\n]+)"
                             rb"-----END CERTIFICATE-----\s*", data)
        require(match, "Expected one local Halcyon WM code-signing certificate")
        return base64.b64decode(b"".join(match[1].split()), validate=True)

    def sign(self, path, certificate):
        # codesign uses the SHA-1 fingerprint as a Keychain selector. The
        # installer pins the full certificate by SHA-256 before and after.
        signer = ["--keychain", self.login_keychain, "--sign", hashlib.sha1(certificate).hexdigest()] \
            if certificate else ["--sign", "-"]
        if certificate:
            print("Signing Halcyon WM · if macOS asks, review the codesign request for " + LOCAL
                  + " in Keychain. Waiting up to five minutes.", file=sys.stderr, flush=True)
        try:
            run("/usr/bin/codesign", "--force", *signer, "--timestamp=none",
                "--identifier", LABEL, str(path), timeout=300 if certificate else 15)
        except Failure as error:
            raise Failure("Signing did not complete. The installed app is unchanged.") from error

    def check_signer(self, path, pin):
        with tempfile.TemporaryDirectory() as folder:
            prefix = str(Path(folder) / "cert")
            run("/usr/bin/codesign", "-d", "--extract-certificates=" + prefix, str(path))
            certificate = checked(Path(prefix + "0")).read_bytes()
        require(digest(certificate) == pin, "Unexpected installed certificate")
        fingerprint = hashlib.sha1(certificate).hexdigest()
        expected = f'identifier "{LABEL}" and certificate leaf = H"{fingerprint}"'
        run("/usr/bin/codesign", "--verify", "--strict", "-R=" + expected, str(path))
        actual = run("/usr/bin/codesign", "-d", "-r-", str(path)).stdout.decode().strip()
        require(actual == "designated => " + expected, "Unexpected local WM code requirement")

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
        return json.loads(run(str(binary), "status", "--json").stdout)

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
        return (login["shortcuts"] == 56 and login["screens"] == count and (login["independent"] or login["imported"] > 0)
                and report.get("mode") == "login" and report.get("state") == "active"
                and report["checkedSecondsAgo"] <= 12 and view.get("nativeWM") is True
                and count == view["confirmed"] == view["freshCounts"] == view["banks"] and
                not view["ownsFocus"] and not view["sleeping"])

    def start(self):
        # Without -k this is idempotent against an already running job.
        run(CTL, "kickstart", f"{self.domain}/{LABEL}", timeout=12)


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
        certificate = None
        if prior or local_signing:
            certificate = self.host.certificate()
            require(certificate and (not prior or digest(certificate) == prior),
                    "Local signing certificate changed. Leaving the installed WM untouched.")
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
            previous = checked(self.manifest).read_bytes() if self.manifest.exists() else None
            old = folder / "prior.app"
            if previous:
                if current == "native" and self.host.loaded(LABEL):
                    # A stopped job still caches the old executable. Do not
                    # boot it out until the replacement signature verifies.
                    status = self.host.status(self.binary)
                    if update:
                        require(status["incumbent"] == "absent", "Another WM became active")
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
            self.probe()
            if state["incumbent"] == "enabled":
                self.host.stage(self.binary)
            if self.conf.exists():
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
