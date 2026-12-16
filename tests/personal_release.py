"""Unprivileged maintenance fixtures. No real Keychain, launchd, or running apps."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import apps
import personal_release as release


class Suite(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.host = MagicMock()
        self.host.certificate.return_value = b"public"
        self.pin = release.digest(b"public")
        self.apps = apps.Apps(self.root)
        self.apps.root = self.root
        self.apps.wm = MagicMock()
        self.apps.bar = MagicMock()

    def test_never_rotate_or_follow_a_symlink(self):
        with self.assertRaises(release.Failure):
            release.enroll_signer(self.root, self.host, release.digest(b"wrong"))
        self.assertIsNone(release.shared_pin(self.root))
        release.enroll_signer(self.root, self.host, self.pin)
        self.host.certificate.return_value = b"other"
        with self.assertRaises(release.Failure):
            release.enroll_signer(self.root, self.host, release.digest(b"other"))
        self.assertEqual(release.shared_pin(self.root), self.pin)
        policy = self.root / "local-signing.json"
        original = policy.rename(self.root / "original")
        policy.symlink_to(original)
        with self.assertRaises(release.Failure):
            release.shared_pin(self.root)

    def test_same_key_separate_identity_no_credentials(self):
        with patch.object(release, "run") as run:
            for host in [apps.bar.Mac(), apps.wm.Host()]:
                host.sign(self.root / "fixture", b"public")
                argv = run.call_args.args
                self.assertEqual(argv[0], "/usr/bin/codesign")
                self.assertEqual(argv[argv.index("--identifier") + 1], host.identifier)
                self.assertIn("--keychain", argv)
                self.assertNotIn("-k", argv)
                self.assertNotIn("-", argv)
            self.assertNotEqual(apps.bar.Mac.identifier, apps.wm.Host.identifier)
            with self.assertRaises(release.Failure):
                release.MacHost().sign(self.root / "fixture", b"public")
        self.assertEqual(run.call_count, 2)

    def test_build_failure_has_no_effect(self):
        release.enroll_signer(self.root, self.host, self.pin)
        with patch.object(apps, "build", side_effect=[Path("bar"), release.Failure("build")]), \
                self.assertRaises(release.Failure):
            self.apps.maintain("update", "all")
        self.assertEqual(self.apps.bar.mock_calls, [])
        self.assertEqual(self.apps.wm.mock_calls, [])

    def test_repair_is_local(self):
        release.enroll_signer(self.root, self.host, self.pin)
        self.apps.bar.verify_binary.return_value = {"installed": "fixture"}
        with patch.object(apps, "build") as build, patch("builtins.print"):
            self.apps.maintain("repair", "bar")
        build.assert_not_called()
        self.apps.bar.repair.assert_called_once_with()
        self.apps.bar.enable.assert_not_called()
        self.assertEqual(self.apps.wm.mock_calls, [])

    def test_no_maintenance_handoff(self):
        release.enroll_signer(self.root, self.host, self.pin)
        self.apps.wm.current.return_value = "native"
        self.apps.wm.host.status.return_value = {"incumbent": "enabled"}
        with self.assertRaises(release.Failure):
            self.apps.maintain("repair", "wm")
        self.apps.wm.enable.assert_not_called()
        self.apps.wm.prepare.assert_not_called()

    def test_specific_targets_only(self):
        for argv in [[], ["repair"], ["update", "/tmp/bad"], ["sign", "bar"],
                     ["enroll", "bar"], ["update", "wm", "extra"]]:
            with self.assertRaises(SystemExit):
                apps.main(argv)


if __name__ == "__main__":
    unittest.main()
