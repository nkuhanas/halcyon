"""Exercise real inactive profiles with both Swift readers and private copies."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import desktop_profiles as profiles
import personal_release as release
import wm_login

FOLDER = ROOT / ".build" / sys.argv[1]
TOOL = FOLDER / "halcyon-profile"
EXAMPLE = ROOT / "profiles/example.json"


class Profiles(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.install = self.root / "Halcyon"
        self.file = self.root / "profile.json"
        self.example = json.loads(EXAMPLE.read_bytes())
        self.file.write_bytes(EXAMPLE.read_bytes())

    def update(self, **changes):
        self.file.unlink()
        self.file.write_text(json.dumps(dict(self.example, **changes)))

    def read(self):
        return profiles.validate(TOOL, self.file)

    def publish(self, managed=False):
        profiles.install(TOOL, self.install, self.read(), managed=managed)

    def test_example_without_login_or_checkout(self):
        translated = subprocess.run([FOLDER / "halcyon-wm-check", "bindings"], capture_output=True,
                                    input=EXAMPLE.read_bytes(), cwd=self.root, check=True)
        self.assertEqual(dict(s.split("\t") for s in translated.stdout.decode().splitlines()), self.example["bindings"])
        a = self.read()
        self.assertEqual((a.shortcuts, len(a.hooks)), (12, 0))
        self.publish()
        path = self.install / "Profiles"
        active = path / "active"
        selected = path / a.revision / "profile.json"
        self.assertEqual(active.stat().st_mode & 0o777, 0o600)
        self.assertEqual(selected.stat().st_mode & 0o777, 0o600)
        before = active.stat().st_ino
        self.publish()
        self.assertEqual(before, active.stat().st_ino)
        self.file.unlink()
        self.assertEqual(a, profiles.current(TOOL, self.install))

    def test_pointer_profile_contract(self):
        device = dict(kind="usbMouse", vendor=2, product=3)
        setting = dict(speed=32, acceleration=0, reverseVertical=True)
        rule = dict(device=device, name="Desk mouse", tuning=setting)
        pad = dict(device=dict(kind="builtInTrackpad", vendor=0, product=0),
                   name="Trackpad", tuning=dict(acceleration=100, reverseVertical=False))
        self.update(pointers=[rule, pad])
        self.publish()
        self.assertEqual(self.read(), profiles.current(TOOL, self.install))
        for changes in ([rule, rule], [dict(rule, name="")], [dict(rule, name="bad\nrule")],
                        [dict(rule, device=dict(device, kind="any"))],
                        [dict(rule, device=dict(device, vendor=False))],
                        [dict(pad, tuning=setting)], [dict(rule, tuning=dict(setting, speed=0))],
                        [dict(rule, tuning=dict(setting, speed=True))],
                        [dict(rule, tuning=dict(setting, reverseVertical=1))],
                        [dict(rule, tuning=dict(setting, acceleration=301))], None):
            with self.subTest(changes=changes):
                self.update(pointers=changes)
                with self.assertRaises(profiles.Failure):
                    self.read()

    def test_ivory_profile(self):
        self.update(theme="ivory")
        self.publish()
        self.assertEqual(self.read().revision, profiles.revision(self.install))

    def test_publication_fence(self):
        self.publish()
        before = profiles.revision(self.install)
        self.update(theme="poimandres-storm")
        with patch.object(profiles, "put", side_effect=OSError("interrupted")), self.assertRaises(OSError):
            self.publish(managed=True)
        self.assertEqual(before, profiles.revision(self.install))
        self.publish(managed=True)
        current = profiles.revision(self.install)
        self.assertNotEqual(before, current)
        self.update(banks=[[1, 2, 3, 4], [5, 6, 7, 8, 9]])
        with self.assertRaises(release.Failure):
            self.publish(managed=True)
        self.assertEqual(current, profiles.revision(self.install))

    def test_tamper(self):
        self.publish()
        base = self.install / "Profiles"
        stored = base / profiles.revision(self.install) / "profile.json"
        stored.chmod(0o644)
        with self.assertRaises(release.Failure):
            profiles.current(TOOL, self.install)
        stored.chmod(0o600)
        stored.write_bytes(stored.read_bytes() + b" ")
        with self.assertRaises(release.Failure):
            self.publish()
        (base / "active").write_text("../")
        with self.assertRaises(release.Failure):
            profiles.current(TOOL, self.install)

    def test_only_checked_properties(self):
        for case in [dict(unknown="ignored"), dict(id="bad/name"), dict(version=True),
                     dict(version=2), dict(focusFollowsPointer=1), dict(version=1.0),
                     dict(cursorFollowsWorkspace=1), dict(cursorFollowsWorkspace=None),
                     dict(cursorFollowsWorkspace="yes"),
                     dict(banks=[[1], [1]]), dict(banks=[[], [1]]), dict(banks=[[0], [1]]),
                     dict(banks=[[1], [21]]), dict(banks=[[1.0], [2]]),
                     dict(ghosttyConfig="../../"), dict(floating=["x"], preserveOnClose=[]),
                     dict(applicationHomes={"a.b": 12}), dict(bindings={"ctrl-alt-f13": "workspace.12"}),
                     dict(bindings={"cmd-s": "workspace.1"}), dict(bindings={"ctrl-alt-f13": "/bin/sh"}),
                     dict(bindings={"ctrl-alt-f13": "app.firefox"}), dict(firefoxProfile="../"),
                     dict(theme="bogus"), dict(bar={"left": ["cpu"], "right": ["cpu"]}),
                     dict(bar={"left": ["vpn"], "right": []}), dict(integrations=["loginApps"]),
                     dict(integrations=["tailscale", "tailscale"]), dict(integrations=["script"])]:
            with self.subTest(case=case), self.assertRaises(release.Failure):
                self.update(**case)
                self.read()
        for bad in (b'{"id":"bad",' + EXAMPLE.read_bytes()[1:], b"{}", bytes(32769), b"[", b"\x80"):
            self.file.write_bytes(bad)
            with self.assertRaises(release.Failure):
                self.read()

    def test_no_code_from_profile(self):
        self.update(integrations=["sleepMode"])
        folder = self.root / "hooks"
        folder.mkdir()
        script = folder / "sleep-mode.sh"
        script.write_text("#!/bin/sh\nexit 13\n")
        script.chmod(0o700)
        with self.assertRaises(release.Failure):
            self.publish()
        self.assertFalse(self.install.exists())
        script.unlink()
        script.symlink_to(EXAMPLE)
        with self.assertRaises(release.Failure):
            self.publish()
        self.file.unlink()
        self.file.symlink_to(EXAMPLE)
        with self.assertRaises(release.Failure):
            self.read()

    def test_registration_health(self):
        for count in (1, 12, 56, 64):
            self.assertTrue(wm_login.routes_ready(dict(shortcuts=count, expectedShortcuts=count)))
        for n in (True, None, 0, 11, 65):
            self.assertFalse(wm_login.routes_ready(dict(shortcuts=n, expectedShortcuts=12)))
        self.assertFalse(wm_login.routes_ready(dict(shortcuts=12, profileRevision="changed")))

    def test_personal_data_stays_private(self):
        result = subprocess.run(["git", "ls-files", "--", "profiles/local"], cwd=ROOT,
                                capture_output=True, check=True)
        self.assertEqual(result.stdout, b"")
        subprocess.run(["git", "check-ignore", "-q", "--no-index", "profiles/local/fixture.json"],
                       cwd=ROOT, check=True)
        # No production code may recover owner data by walking the checkout.
        for name in ("halcyon-wm", "halcyon-bar"):
            image = (FOLDER / name).read_bytes()
            for literal in (b"code/dotfiles/", b"arch-hyprland-dotfiles", b"firefox_default_profile_name=",
                            b"com.hnc.Discord", b"org.keepassxc.keepassxc"):
                self.assertFalse(literal in image, (name, literal))


if __name__ == "__main__":
    os.umask(0o077)
    unittest.main(argv=sys.argv[:1] + sys.argv[2:])
