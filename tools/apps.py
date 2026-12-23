"""Maintenance of the owner's enrolled apps. No agent or IPC entry point."""
import contextlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bar_login as bar
import capture_release as capture
import desktop_profiles as profiles
import files_release as files
import input_release as pointer
import keyboard_release as keyboard
import media_release as media
import wm_login as wm
from personal_release import (BAR, WM, INPUT, SETTINGS, PRODUCTS, Failure, enroll_signer,
                              require, run, shared_pin, signing_certificate, wait_for)

ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "profiles/local/profile.json"
USAGE = ("tools/apps.sh status | log [--help] | signing-check | enroll | install {capture|media|input|settings|files} | "
         "files {status|theme|folder-default|handlers {check [FILE]|apply}|browse /folder|reveal /file} | "
         "keyboard {check|install|apply|status|enable|bypass} | "
         "input {check|verify|enable} | {update|repair} {bar|wm|capture|media|input|settings|files|all} | "
         "system {check [FILE]|install|status} | profile {check [FILE]|install|apply}")


def build(name):
    product = "halcyon-" + name
    result = subprocess.run([ROOT / "tools/build.sh", "release", product], cwd=ROOT,
                            stdin=subprocess.DEVNULL)
    require(result.returncode == 0, "Build failed. No running app was changed.")
    return ROOT / ".build/release" / product


class Apps:
    def __init__(self, home):
        self.wm = wm.Install(home, wm.Host())
        self.bar = bar.Install(home, bar.Mac())
        self.capture = capture.Install(home, capture.CaptureHost())
        self.input = pointer.Input(home, pointer.Host(INPUT))
        self.files = files.Install(home, files.Host())
        self.media = media.Install(home, media.Host())
        self.settings = pointer.Settings(home, pointer.Host(SETTINGS))
        self.root = self.bar.root.parent

    def profile(self, operation, path=PROFILE):
        tool = build("profile")
        candidate = profiles.validate(tool, path)
        if operation == "check":
            print("Profile valid · " + candidate.summary())
            return
        require(operation in ("install", "apply") and path == PROFILE, "Only the private profile can be installed")
        if operation == "install" and not any(os.path.lexists(item) for item in (self.wm.agent, self.bar.native)):
            # A fresh profile needs no login items or Applications directory.
            profiles.install(tool, self.root, candidate, managed=False)
        else:
            self.select_profile(operation, tool, candidate)
        mode = "active" if operation == "apply" else "selected for next launch"
        print(f"Profile {mode} · " + candidate.summary())
        stale = self.unreadable(candidate.revision)
        require(not stale, "These apps cannot read this profile. Run " +
                " and ".join(f"tools/apps.sh update {name}" for name in stale))

    def unreadable(self, revision):
        """On-demand apps read the profile when they open, long after it was selected."""
        items = [("capture", self.capture), ("settings", self.settings), ("files", self.files), ("media", self.media)]
        return [name for name, item in items if item.enrolled() and run(
            str(item.app / item.binary), "profile-check", codes=range(256)).stdout.strip() != revision.encode()]

    def select_profile(self, operation, tool, candidate):
        if self.input.registered():
            require("pointers" in profiles.document(candidate.data),
                    "An enrolled Input service requires a pointer profile (use an empty list for none)")
        with self.wm.lock(), self.bar.exclusive():
            if operation == "apply":
                self.apply_profile(tool, candidate)
                return
            profiles.install(tool, self.root, candidate, managed=os.path.lexists(self.wm.agent))

    def apply_profile(self, tool, candidate):
        # No signing or app build. This command only refreshes an enrolled,
        # running suite. A repair stays a distinct, explicit operation.
        require(shared_pin(self.root), "No shared signer")
        self.wm.verify()
        binary = self.bar.installed()
        self.bar.verify_binary(binary)
        require(self.wm.current() == "native" and self.wm.host.loaded(WM) and self.bar.mac.loaded(BAR)
                and self.wm.host.active(self.wm.binary, binary), "Start with a healthy native session")
        before = self.wm.host.status(self.wm.binary)
        prior = self.bar.mac.report(binary)["view"]
        require(before["login"].get("profileRevision") and prior.get("profileRevision"),
                "Update both apps before applying profile edits")
        if before["login"]["profileRevision"] != candidate.revision:
            self.wm.check_refresh()
        profiles.install(tool, self.root, candidate, managed=True)
        for product in (binary, self.wm.binary):
            require(run(str(product), "profile-check").stdout.strip() == candidate.revision.encode(),
                    "Installed product did not confirm the profile. Neither app has been stopped.")
        if prior["profileRevision"] != candidate.revision:
            self.bar.mac.preflight(binary)
            self.bar.mac.stop(binary)
            self.bar.mac.load(self.bar.native)
            self.bar.mac.confirm(binary)
        require(self.bar.mac.report(binary)["view"].get("profileRevision") == candidate.revision,
                "The bar did not load the selected profile")
        if before["login"]["profileRevision"] != candidate.revision:
            require(self.wm.host.active(self.wm.binary, binary), "WM changed during profile update")
            self.wm.check_refresh()
            self.wm.host.unload(WM)
            wait_for(lambda: not self.wm.host.status(self.wm.binary).get("held"), 10,
                     "The retiring native session still holds its writer lock")
            self.wm.enable(relaunch=True)
        after = self.wm.host.status(self.wm.binary)
        require(after["active"] and after["login"].get("profileRevision") == candidate.revision,
                "The WM did not confirm the profile")
        if self.input.registered() and self.input.host.loaded(INPUT):
            self.input.refresh()

    def status(self):
        pin = shared_pin(self.root)
        print("Local signer · " + ("pinned" if pin else "not enrolled"))
        revision = profiles.revision(self.root)
        print("Profile · " + (revision[:12] if revision else "not selected"))
        failures = []
        for name in ("bar", "wm"):
            try:
                if name == "wm":
                    target = self.wm
                    record = target.verify()
                    require(target.current() == "native", "Missing WM login registration")
                    snapshot = target.host.status(target.binary)
                    login = snapshot.get("login") or {}
                    healthy = target.host.loaded(WM) and snapshot.get("active")
                    loaded = login.get("profileRevision")
                    screens = login.get("screens", 0)
                    details = f"{screens} {'display' if screens == 1 else 'displays'}"
                else:
                    target = self.bar
                    file = target.installed()
                    record = target.verify_binary(file) or {"installed": file.parent.name}
                    snapshot = target.mac.report(file)
                    view = snapshot.get("view") or {}
                    healthy = (target.mac.loaded(BAR) and target.mac.ready(snapshot, target.mac.running("halcyon-wm")))
                    loaded = view.get("profileRevision")
                    details = f"panels {view.get('confirmed', 0)} · fresh banks {view.get('freshCounts', 0)}"
                    activity = view.get("activityFeed")
                    if activity in ("live", "snapshot", "gap", "paused", "loading", "unavailable"):
                        details += f" · activity {activity}"
                        if view.get("alertsMuted") is True:
                            details += " · alerts muted"
                if revision:
                    details += " · " + ("profile current" if loaded == revision else "profile pending next launch")
                signature = "signed" if record.get("signer") else "ad hoc"
                state = "active" if healthy else "needs attention"
                print(f"{name} · {state} · {signature} · {record['installed'][:12]} · {details}")
                if not healthy:
                    failures.append(name)
            except (Failure, OSError, KeyError, TypeError, ValueError, plistlib.InvalidFileException) as error:
                print(f"{name} · verification failed · {error}")
                failures.append(name)
        if self.capture.enrolled():
            try:
                record = self.capture.verify()
                print(f"capture · on demand · signed · {record['installed'][:12]} · permission checked on use")
            except (Failure, OSError, KeyError, TypeError, ValueError, plistlib.InvalidFileException) as error:
                print(f"capture · verification failed · {error}")
                failures.append("capture")
        for name, bundle in [("input", self.input), ("settings", self.settings), ("files", self.files), ("media", self.media)]:
            if not bundle.enrolled():
                continue
            try:
                record = bundle.verify()
                mode = self.input.summary() if name == "input" else "on demand"
                print(f"{name} · signed · {record['installed'][:12]} · {mode}")
                if name == "input" and self.input.registered() and not self.input.ready():
                    failures.append(name)
            except (Failure, OSError, KeyError, TypeError, ValueError, plistlib.InvalidFileException) as error:
                print(f"{name} · verification failed · {error}")
                failures.append(name)
        for name in self.unreadable(revision) if revision else []:
            print(f"{name} · cannot read the selected profile · run tools/apps.sh update {name}")
            if name not in failures:
                failures.append(name)
        require(not failures, "Check " + " and ".join(failures) + " before updating")

    def signing_check(self, expected):
        # Copy both verified installations. Never sign a user-supplied path.
        public = signing_certificate(self.wm.host, expected)
        self.wm.verify()
        installed = self.bar.installed()
        self.bar.verify_binary(installed, migrating=True)
        with tempfile.TemporaryDirectory() as folder:
            for host, source in [(self.wm.host, self.wm.app), (self.bar.mac, installed)]:
                copy = Path(folder) / source.name
                if source.is_dir():
                    shutil.copytree(source, copy, symlinks=True)
                else:
                    shutil.copyfile(source, copy)
                    copy.chmod(0o700)
                start = time.monotonic_ns()
                host.sign(copy, public)
                elapsed = (time.monotonic_ns() - start) / 1e6
                host.verify(copy)
                host.check_signer(copy, expected)
                print(f"{host.identifier} · temporary signature verified · {elapsed:.1f} ms")

    def enroll(self):
        # Opt in from the existing signed WM exactly once. Verify the identity
        # and its ability to sign both targets before selecting any new image.
        with self.wm.lock(), self.bar.exclusive():
            record = self.wm.verify()
            pin = record.get("signer")
            require(pin and self.wm.current() == "native", "An installed signed WM is required")
            binary = self.bar.installed()
            old = self.bar.verify_binary(binary, migrating=True)
            if old and shared_pin(self.root) == pin:
                print("Both apps are already enrolled")
                return
            self.signing_check(pin)
            # Check the signed copy before changing signers or stopping a process.
            staged = self.bar.stage(binary, pending_pin=pin)
            enroll_signer(self.root, self.wm.host, pin)
            self.bar.enable(staged)
            print("Local signing enrolled · WM kept running · signed bar verified")

    def maintain(self, operation, scope):
        selected = (scope,)
        if scope == "all":
            # Input goes last: it is ready only once linked to a WM on the selected profile.
            selected = (*(name for name in ("files", "settings", "media", "capture") if getattr(self, name).enrolled()),
                        "bar", "wm", *(("input",) if self.input.enrolled() else ()))
        require(shared_pin(self.root), "First enroll the existing signed WM with tools/apps.sh enroll")
        # Build every selected target before interrupting either. Upgrade one
        # at a time so a verified bar is available for the WM health check.
        sources = {name: build(name) for name in selected} if operation in ("update", "install") else {}
        if sources:
            tool = build("profile")
            try:
                profiles.current(tool, self.root)
            except Failure as error:
                # A new profile format. Select the edited private profile now,
                # just before the apps that can read it replace the old ones.
                advice = f"{error}. Edit profiles/local/profile.json for this build, then run tools/apps.sh update all"
                require(str(error) == "Invalid profile · version" and scope == "all", advice)
                try:
                    candidate = profiles.validate(tool, PROFILE)
                except Failure as invalid:
                    raise Failure(advice) from invalid
                self.select_profile("install", tool, candidate)
                print("Profile selected for the new format · " + candidate.summary())
        for name in selected:
            if name in ("capture", "media", "input", "settings", "files"):
                record = getattr(self, name).maintain(operation, sources.get(name))
                mode = self.input.summary() if name == "input" else "on demand"
                print(f"{name} · {mode} · verified {record['installed'][:12]}")
                continue
            if name == "bar":
                with self.bar.exclusive():
                    if name in sources:
                        self.bar.installed()  # no implicit login registration
                        self.bar.enable(self.bar.stage(sources[name]))
                    else:
                        self.bar.repair()
                    binary = self.bar.installed()
                    release = self.bar.verify_binary(binary)
            else:
                with self.wm.lock():
                    self.wm.verify()
                    require(self.wm.current() == "native", "The WM is not registered")
                    self.wm.bar()
                    if name in sources:
                        self.wm.prepare(sources[name], update=True)
                    self.wm.enable(relaunch=True)
                    release = self.wm.verify()
            print(f"{name} · active · verified {release['installed'][:12]}")


def main(args):
    require(os.getuid() != 0, "Run as the logged-in owner")
    apps = Apps(Path.home())
    if args == ["status"]:
        apps.status()
    elif args in (["profile", "check"], ["profile", "install"], ["profile", "apply"]):
        apps.profile(args[1])
    elif len(args) == 3 and args[:2] == ["profile", "check"]:
        apps.profile("check", Path(args[2]))
    elif args == ["system", "status"]:
        apps.input.verify()
        print(run(str(apps.input.app / apps.input.binary), "--suite-status").stdout.decode().strip())
    elif args in (["system", "install"], ["system", "check"]) or (len(args) == 3 and args[:2] == ["system", "check"]):
        stage = args[1] == "install"
        source = Path(args[2]) if len(args) == 3 else PROFILE.parent / "system.json"
        with apps.bar.exclusive() if stage else contextlib.nullcontext():
            count, network = profiles.system(build("profile"), source, apps.root if stage else None)
        mode = "staged for next bar start · this login skipped" if stage else "valid"
        print(f"System · {mode} · {count} login apps · network policy {'configured' if network else 'off'}")
    elif args == ["signing-check"]:
        pin = shared_pin(apps.root)
        require(pin, "No shared signing pin")
        apps.signing_check(pin)
    elif args == ["enroll"]:
        apps.enroll()
    elif args[:2] == ["files", "handlers"] and (args[2:] in (["check"], ["apply"]) or len(args) == 4 and args[2] == "check"):
        source = Path(args[3]) if len(args) == 4 else PROFILE.parent / "handlers.json"
        apps.files.handlers(profiles.read_file(source, 65536), args[2] == "apply")
    elif len(args) >= 2 and args[0] == "files":
        apps.files.command(args[1:])
    elif len(args) == 2 and args[0] == "keyboard":
        keyboard.command(apps.input, args[1], PROFILE.parent)
    elif args == ["input", "verify"]:
        with apps.input.exclusive():
            apps.input.verify()
            result = run(str(apps.input.app / apps.input.binary), "--verify")
            print(result.stdout.decode().strip())
    elif args == ["input", "check"]:
        with apps.input.exclusive():
            r = apps.input.assess()
            print("Input · Accessibility " + ("allowed" if r["access"] else "needed")
                  + " · device lookup " + ("available" if r["sender"] else "unavailable")
                  + " · scroll filter " + ("allowed" if r["tap"] else "unavailable")
                  + " · keyboard filter " + ("allowed" if r.get("keyboard") else "unavailable"))
    elif args == ["input", "enable"]:
        profiles.current(build("profile"), apps.root)
        apps.input.enable()
        print(apps.input.summary())
    elif len(args) == 2 and args[0] == "install" and args[1] in ("capture", "media", "input", "settings", "files"):
        apps.maintain(*args)
    elif len(args) == 2 and args[0] in ("repair", "update") and args[1] in (*PRODUCTS, "all"):
        apps.maintain(*args)
    else:
        sys.exit("Usage: " + USAGE)


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main(sys.argv[1:])
    except (Failure, OSError, ValueError, KeyError, TypeError, IndexError, plistlib.InvalidFileException) as error:
        sys.exit("Halcyon · " + str(error))
