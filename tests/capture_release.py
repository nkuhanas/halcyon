"""Isolated installation and repair. Never invoke Keychain, a desktop app or launchd."""
import fcntl
import os
from pathlib import Path
import plistlib
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import apps
import capture_release as capture
import personal_release as release


class Host:
    identifier = release.CAPTURE

    def __init__(self):
        self.signatures = 0
        self.fail = False

    def certificate(self):
        return b"test-identity"

    def sign(self, path, cert):
        self.signatures += 1
        assert cert == self.certificate()
        data = (path / capture.BINARY).read_bytes() + b"-signed"
        release.put(path / capture.BINARY, data, 0o700)
        (path / capture.SEAL).parent.mkdir(mode=0o700)
        release.put(path / capture.SEAL, release.digest(data).encode())

    def verify(self, path):
        if path.is_dir():
            release.require((path / capture.SEAL).read_text() == release.digest((path / capture.BINARY).read_bytes()),
                            "invalid bytes")

    def check_signer(self, path, pin):
        release.require(pin == release.digest(self.certificate()), "unexpected signer")

    def preflight(self, path):
        release.require(not self.fail, "preflight")


class CaptureRelease(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.host = Host()
        self.capture = capture.Install(self.home, self.host)
        self.capture.app.parent.mkdir(mode=0o700)
        self.capture.root.parent.mkdir(parents=True, mode=0o700)
        self.pin = release.digest(self.host.certificate())
        release.enroll_signer(self.capture.root.parent, self.host, self.pin)
        self.source = self.home / "halcyon-capture"
        release.put(self.source, b"one", 0o700)
        self.image = self.capture.app / capture.BINARY

    def install(self):
        self.capture.maintain("install", self.source)

    def test_update_is_explicit_and_never_a_login_service(self):
        self.assertFalse(self.capture.enrolled())
        with self.assertRaises(FileNotFoundError):
            self.capture.maintain("update", self.source)
        self.install()
        self.assertEqual(self.capture.verify()["signer"], self.pin)
        with self.assertRaises(release.Failure):
            self.install()
        self.capture.maintain("update", self.source)
        self.assertEqual(self.host.signatures, 1)
        self.source.write_bytes(b"two")
        self.capture.maintain("update", self.source)
        self.assertEqual(self.host.signatures, 2)
        self.assertEqual(self.capture.verify()["binary"], b"two-signed")
        self.assertFalse((self.home / "Library/LaunchAgents").exists())
        self.assertFalse((self.home / ".config").exists())

    def test_update_replaces_a_changed_property_list(self):
        self.install()
        changed = plistlib.dumps({**plistlib.loads(capture.info()), "NSCameraUsageDescription": "test"})
        with patch.object(self.capture, "info", return_value=changed):
            with self.assertRaises(release.Failure):
                self.capture.verify()
            self.capture.maintain("update", self.source)  # the same program
            self.assertEqual((self.capture.app / "Contents/Info.plist").read_bytes(), changed)
            self.capture.verify()
        self.assertEqual(self.host.signatures, 2)

    def test_private_repair_after_missing_and_corrupt_install(self):
        self.install()
        self.image.write_bytes(b"modified")
        with self.assertRaises(release.Failure):
            self.capture.verify()
        self.capture.maintain("repair")
        self.assertEqual(self.image.read_bytes(), b"one-signed")
        shutil.rmtree(self.capture.app)
        self.capture.maintain("repair")
        self.assertEqual(self.capture.verify()["binary"], b"one-signed")
        self.assertEqual(self.host.signatures, 1)

    def test_in_use_and_invalid_update_do_not_interrupt(self):
        self.install()
        self.source.write_bytes(b"new")
        with (self.capture.root / "release.lock").open("rb") as guard:
            fcntl.flock(guard, fcntl.LOCK_SH | fcntl.LOCK_NB)
            with self.assertRaises(release.Failure):
                self.capture.maintain("update", self.source)
        self.host.fail = True
        with self.assertRaises(release.Failure):
            self.capture.maintain("update", self.source)
        self.assertEqual(self.capture.verify()["binary"], b"one-signed")

    def test_reject_linked_or_unknown_files(self):
        self.install()
        stranger = self.capture.app / "unrelated"
        stranger.symlink_to(self.source)
        with self.assertRaises(release.Failure):
            self.capture.maintain("repair")
        self.assertTrue(stranger.is_symlink())
        self.assertEqual(self.source.read_bytes(), b"one")

    def test_reject_bad_receipt_or_signature(self):
        self.install()
        info = self.capture.read()
        info["binary"] = b"not the same"
        self.capture.receipt.write_bytes(plistlib.dumps(info))
        with self.assertRaises(release.Failure):
            self.capture.maintain("repair")
        self.assertEqual(self.image.read_bytes(), b"one-signed")

    def test_failure_after_publication(self):
        self.install()
        self.source.write_bytes(b"two")
        with patch.object(self.capture, "verify", side_effect=[self.capture.verify(), release.Failure("post")]):
            with self.assertRaises(release.Failure):
                self.capture.maintain("update", self.source)
        self.assertEqual(self.capture.verify()["binary"], b"one-signed")

    def test_products_have_separate_identities(self):
        self.assertEqual(len(set(release.PRODUCTS.values())), 7)
        self.assertEqual(plistlib.loads(capture.info())["CFBundleIdentifier"], capture.CaptureHost.identifier)
        self.assertIn("NSMicrophoneUsageDescription", plistlib.loads(capture.info()))
        with patch.object(apps.Apps, "maintain") as maintain:
            apps.main(["install", "capture"])
            maintain.assert_called_once_with("install", "capture")
            for other in [["install", "wm"], ["install", "all"], ["install", "anything"]]:
                with self.assertRaises(SystemExit):
                    apps.main(other)


if __name__ == "__main__":
    os.umask(0o077)
    unittest.main()
