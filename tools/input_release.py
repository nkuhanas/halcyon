"""Signed Input and Settings. Installing either bundle does not activate any device."""
import json
import os
from pathlib import Path
import plistlib
import uuid

import bundle_release as bundle
from desktop_profiles import revision
from personal_release import (INPUT, SETTINGS, MacHost, checked, put, require, run, wait_for)


class Host(MacHost):
    def __init__(self, identifier):
        super().__init__()
        require(identifier in (INPUT, SETTINGS), "Unexpected product")
        self.identifier = identifier

    def preflight(self, binary):
        title = "Halcyon Input" if self.identifier == INPUT else "Halcyon Settings"
        require(run(str(binary), "--help").stdout.startswith((title + "\n").encode()), "Unexpected app entry point")


class App(bundle.Install):
    def info(self):
        return plistlib.dumps({
            "CFBundleName": f"Halcyon {self.name}", "CFBundleDisplayName": f"Halcyon {self.name}",
            "CFBundleExecutable": self.binary.name, "CFBundleIdentifier": self.host.identifier,
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1",
            "LSMinimumSystemVersion": "26.0", "LSUIElement": self.host.identifier == INPUT,
            "NSHighResolutionCapable": True, "NSPrincipalClass": "NSApplication",
        })


class Settings(App):
    name = "Settings"
    binary = Path("Contents/MacOS/halcyon-settings")


class Input(App):
    name = "Input"
    binary = Path("Contents/MacOS/halcyon-input")

    def __init__(self, home, host):
        super().__init__(home, host)
        self.agent = home / "Library/LaunchAgents" / (INPUT + ".plist")

    def definition(self):
        return plistlib.dumps({
            "Label": INPUT, "ProgramArguments": [str(self.app / self.binary), "--login"],
            "LimitLoadToSessionType": "Aqua", "RunAtLoad": True, "KeepAlive": False,
            "ProcessType": "Interactive", "Umask": 0o077,
        })

    def registered(self):
        if not os.path.lexists(self.agent):
            return False
        require(checked(self.agent).read_bytes() == self.definition(), "Unrecognized Input login job")
        return True

    def current(self):
        result = run(str(self.app / self.binary), "--status", codes=(0, 3))
        if result.returncode != 0:
            return None
        return json.loads(result.stdout)

    def keyboard(self, selected):
        # Presence of an installed map is deliberately insufficient. A bypass
        # removes the enrollment marker and must remain a healthy mouse-only job.
        marker = self.root / "keyboard.active"
        if not os.path.lexists(marker):
            return None
        enrolled = checked(marker, limit=64).read_bytes().decode()
        profile = self.root.parent / "Profiles" / selected / "profile.json"
        if json.loads(checked(profile).read_bytes()).get("id") != enrolled:
            return None
        result = run(str(self.app / self.binary), "--keyboard-status", codes=(0, 3))
        return json.loads(result.stdout) if result.returncode == 0 else {}

    @staticmethod
    def keyboard_ready(report, state):
        return report is None or (report.get("mode") == "ready" and report.get("devices", 0) > 0
                                  and report.get("connected") is True and report.get("profile") == state["profile"]
                                  and report.get("pid") == state["pid"] and report.get("birth") == state["birth"])

    def summary(self):
        if not self.registered():
            return "installed · not enabled"
        state = self.current()
        if not state or not self.host.loaded(INPUT):
            return "stopped · tools/apps.sh input enable"
        states = state["states"]
        count = sum(s != "offline" for s in states)
        mode = state["wheel"]
        active = revision(self.root.parent)
        selected = state["profile"] == active
        keyboard = self.keyboard(active) if selected else None
        detail = ""
        if keyboard is not None:
            detail = " · keys + WM ready" if self.keyboard_ready(keyboard, state) else " · check keyboard status"
        return (f"active · {count}/{len(states)} attached · {states.count('verified')} confirmed · "
                f"wheel {mode}" + detail + ("" if selected else " · profile pending"))

    def assess(self):
        # A Terminal invocation can inherit another app's TCC decisions.
        # Ask only the signed LS instance. Never raise an Accessibility prompt.
        self.verify()
        # A very short app can exit before open -W resolves its PID.
        # Completion is the atomic response for this exact invocation.
        receipt = str(uuid.uuid4()).upper()
        path = self.root / ("access-" + receipt + ".json")
        require(not os.path.lexists(path), "Input readiness token collision")
        try:
            run("/usr/bin/open", "-gjn", str(self.app), "--args", "--assess", receipt, timeout=8)
            wait_for(path.is_file, 5, "Input did not return its permission check")
            report = json.loads(checked(path, limit=256).read_bytes())
            require(set(report) in ({"access", "sender", "tap"}, {"access", "sender", "tap", "keyboard"}) and all(type(x) is bool for x in report.values()),
                    "Invalid Input readiness result")
            return report
        finally:
            path.unlink(missing_ok=True)

    def ready(self):
        if not self.host.loaded(INPUT):
            return False
        data = self.current()
        return (data and data["profile"] == revision(self.root.parent) and data["wheel"] in ("inactive", "ready")
                and self.keyboard_ready(self.keyboard(data["profile"]), data))

    def start(self):
        if not self.host.loaded(INPUT):
            self.host.load(self.agent)
        elif not self.host.running(self.binary.name):
            self.host.start(INPUT)
        wait_for(self.ready, 8, "Input has not confirmed the profile. Check tools/apps.sh status and keyboard status.")

    def refresh(self):
        with self.exclusive():
            self.verify()
            require(self.registered() and self.host.loaded(INPUT), "Input job changed")
            # Wake the existing owner. It reopens the checked immutable profile.
            run("/usr/bin/notifyutil", "-p", f"user.uid.{os.getuid()}.io.halcyon.pointerPreferences.v1.local")
            wait_for(self.ready, 8, "Input has not confirmed the selected profile")

    def enable(self):
        with self.exclusive():
            self.verify()
            selected = revision(self.root.parent)
            require(selected, "Install a profile first")
            file = self.root.parent / "Profiles" / selected / "profile.json"
            rules = json.loads(checked(file).read_bytes()).get("pointers")
            require(rules is not None, "Select a native pointer profile first")
            require(not self.host.running("LinearMouse"), "Close LinearMouse before enabling Input")
            if any(rule["tuning"]["reverseVertical"] for rule in rules):
                result = self.assess()
                require(result["sender"], "This macOS build cannot attribute wheel events")
                require(result["access"], "Enable Halcyon Input in Privacy & Security → Accessibility")
                require(result["tap"], "macOS did not allow the scroll filter")
            if not self.registered():
                require(not self.host.loaded(INPUT), "Another Input service owns this label")
                checked(self.agent.parent, directory=True)
                put(self.agent, self.definition())
            self.start()

    def replace(self, staged, record, write_receipt):
        # Only interrupt a registered writer after staging and signing have succeeded.
        registered = self.registered()
        active = self.host.loaded(INPUT)
        require(registered or not active, "Another job owns this login label")
        if active:
            self.host.unload(INPUT)
            wait_for(lambda: not self.host.running(self.binary.name), 5, "Input is still exiting")
        require(not self.host.running(self.binary.name), "Close the standalone Input app first")
        super().replace(staged, record, write_receipt)
        if active:
            self.start()
