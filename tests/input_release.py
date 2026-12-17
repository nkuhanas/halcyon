"""Private fake launch host. No launchctl, profiles, code signing or event taps."""
import fcntl
import json
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import bundle_release as bundle
import input_release as release
import personal_release as keys


class Host:
    def __init__(self, product):
        self.identifier = product
        self.incumbent = False
        self.live = False
        self.events = []
        self.reject = False

    def certificate(self):
        return b"private-test"

    def sign(self, path, cert):
        keys.require(cert == self.certificate(), "signer")
        binary = path / "Contents/MacOS" / plistlib.loads((path / bundle.INFO).read_bytes())["CFBundleExecutable"]
        keys.put(binary, binary.read_bytes() + b" signed", 0o700)
        (path / bundle.SEAL).parent.mkdir()
        keys.put(path / bundle.SEAL, keys.digest(binary.read_bytes()).encode())

    def verify(self, path):
        if path.is_file():
            return
        info = plistlib.loads((path / bundle.INFO).read_bytes())
        binary = path / "Contents/MacOS" / info["CFBundleExecutable"]
        keys.require(info["CFBundleIdentifier"] == self.identifier, "identity")
        keys.require((path / bundle.SEAL).read_text() == keys.digest(binary.read_bytes()), "image")

    def preflight(self, binary):
        keys.require(not self.reject and binary.is_file(), "rejected")

    def check_signer(self, path, pin):
        keys.require(pin == keys.digest(self.certificate()), "certificate")

    def loaded(self, label):
        keys.require(label == keys.INPUT, "unexpected job")
        return self.live

    def running(self, name):
        return self.incumbent if name == "LinearMouse" else self.live

    def unload(self, label):
        keys.require(self.live and label == keys.INPUT, "already stopped")
        self.live = False
        self.events.append("unload")

    def load(self, agent):
        info = plistlib.loads(agent.read_bytes())
        keys.require(not self.live and info["Label"] == keys.INPUT, "already loaded")
        self.live = True
        self.events.append("load")


class Bundles(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        self.host = Host(keys.INPUT)
        self.service = release.Input(self.home, self.host)
        self.editor = release.Settings(self.home, Host(keys.SETTINGS))
        self.service.app.parent.mkdir(mode=0o700)
        self.service.agent.parent.mkdir(parents=True, mode=0o700)
        self.root = self.service.root.parent
        self.root.mkdir(parents=True, mode=0o700)
        keys.enroll_signer(self.root, self.host, keys.digest(self.host.certificate()))
        self.source = self.home / "artifact"
        keys.put(self.source, b"one", 0o700)
        self.service.maintain("install", self.source)
        self.revision = "f" * 64
        version = self.root / "Profiles" / self.revision
        version.mkdir(mode=0o700, parents=True)
        keys.put(version.parent / "active", self.revision.encode())
        keys.put(version / "profile.json", json.dumps({"pointers": [{"tuning": {"reverseVertical": True}}]}).encode())

    def test_install_and_repair_are_passive(self):
        self.assertFalse(self.service.registered())
        self.assertFalse(self.host.live)
        for target in (self.editor, self.service):
            if target is self.editor:
                target.maintain("install", self.source)
            image = target.app / target.binary
            expected = image.read_bytes()
            image.unlink()
            target.maintain("repair")
            self.assertEqual(image.read_bytes(), expected)
            with (target.root / "release.lock").open("rb") as lease:
                fcntl.flock(lease, fcntl.LOCK_SH)
                with self.assertRaises(keys.Failure):
                    target.maintain("update", self.source)
        self.assertEqual(self.host.events, [])

    def test_enrollment_requires_single_owner_and_complete_grant(self):
        self.host.incumbent = True
        with self.assertRaises(keys.Failure):
            self.service.enable()
        self.host.incumbent = False
        for flag in ("access", "sender", "tap"):
            readiness = dict(access=True, sender=True, tap=True)
            readiness[flag] = False
            with patch.object(self.service, "assess", return_value=readiness), self.assertRaises(keys.Failure):
                self.service.enable()
        self.assertFalse(self.service.registered())
        self.assertFalse(self.host.live)

    def test_mouse_status_cannot_mask_broken_keyboard_after_an_update(self):
        state = dict(profile=self.revision, pid=100, birth=500, wheel="ready", states=["verified"])
        receipt = dict(profile=self.revision, pid=100, birth=500, devices=1, mode="ready", connected=True)
        marker = self.service.root / "keyboard.active"
        keys.put(self.root / "Profiles" / self.revision / "profile.json", b'{"id":"sample","pointers":[]}')
        self.host.live = True
        with patch.object(self.service, "current", return_value=state), patch.object(release, "run") as call:
            self.assertTrue(self.service.ready())
            keys.put(marker, b"other")
            self.assertTrue(self.service.ready())
            call.assert_not_called()
            keys.put(marker, b"sample")
            call.return_value.returncode = 3
            self.assertFalse(self.service.ready())
            call.return_value.returncode = 0
            for change in [dict(connected=False), dict(mode="mapping"), dict(birth=501),
                           dict(pid=101), dict(profile="old"), dict(devices=0)]:
                call.return_value.stdout = json.dumps({**receipt, **change})
                self.assertFalse(self.service.ready(), change)
            call.return_value.stdout = json.dumps(receipt)
            self.assertTrue(self.service.ready())
            self.assertEqual(call.call_args.args[-1], "--keyboard-status")

    def test_repeated_enable_update_and_bad_stage(self):
        with patch.object(self.service, "assess", return_value=dict(access=True, sender=True, tap=True)), \
             patch.object(self.service, "current", return_value=dict(profile=self.revision, wheel="ready")):
            self.service.enable()
            self.service.enable()
            info = plistlib.loads(self.service.agent.read_bytes())
            self.assertEqual(info["ProgramArguments"], [str(self.service.app / self.service.binary), "--login"])
            self.assertTrue(info["RunAtLoad"])
            self.assertFalse(info["KeepAlive"])
            self.assertEqual(self.host.events, ["load"])
            self.service.maintain("update", self.source)
            keys.put(self.source, b"two", 0o700)
            self.host.reject = True
            with self.assertRaises(keys.Failure):
                self.service.maintain("update", self.source)
            self.assertTrue(self.host.live)
            self.host.reject = False
            self.service.maintain("update", self.source)
            self.assertEqual(self.host.events, ["load", "unload", "load"])
            self.assertEqual(self.service.verify()["binary"], b"two signed")

    def test_foreign_job_and_stale_receipt(self):
        self.host.live = True
        with self.assertRaises(keys.Failure):
            self.service.enable()
        self.assertEqual(self.host.events, [])
        for state in (None, dict(profile="old", wheel="ready"), dict(profile=self.revision, wheel="conflict")):
            with patch.object(self.service, "current", return_value=state):
                self.assertFalse(self.service.ready())
        keys.put(self.service.agent, b"foreign")
        with self.assertRaises(keys.Failure):
            self.service.registered()


if __name__ == "__main__":
    unittest.main()
