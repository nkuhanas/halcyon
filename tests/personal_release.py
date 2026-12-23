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

    def test_update_all_selects_a_new_profile_format(self):
        release.enroll_signer(self.root, self.host, self.pin)
        order = []
        for name in ("files", "settings", "media", "capture", "input"):
            target = MagicMock()
            target.enrolled.return_value = True
            target.maintain.side_effect = lambda *_, name=name: order.append(name) or {"installed": name}
            setattr(self.apps, name, target)
        self.apps.input.summary.return_value = "ready"
        self.apps.bar.stage.side_effect = lambda _: order.append("bar")
        self.apps.bar.verify_binary.return_value = {"installed": "bar"}
        self.apps.wm.enable.side_effect = lambda **_: order.append("wm")
        self.apps.wm.verify.return_value = {"installed": "wm"}
        self.apps.wm.current.return_value = "native"
        candidate = MagicMock()
        old = release.Failure("Invalid profile · version")
        with patch.object(apps, "build", side_effect=lambda name: Path(name)), patch("builtins.print"), \
                patch.object(apps.profiles, "current", side_effect=old), \
                patch.object(apps.profiles, "validate", return_value=candidate) as validate, \
                patch.object(self.apps, "select_profile", side_effect=lambda *_: order.append("profile")):
            self.apps.maintain("update", "all")
            validate.assert_called_once_with(Path("profile"), apps.PROFILE)
        # Input last: its readiness needs a WM on the selected profile.
        self.assertEqual(order, ["profile", "files", "settings", "media", "capture", "bar", "wm", "input"])
        # An unedited private profile, any other unreadable profile, or a single app, changes nothing.
        order.clear()
        with patch.object(apps, "build", side_effect=lambda name: Path(name)), \
                patch.object(apps.profiles, "current", side_effect=old), \
                patch.object(apps.profiles, "validate", side_effect=old), \
                self.assertRaisesRegex(release.Failure, "Edit profiles/local/profile.json"):
            self.apps.maintain("update", "all")
        self.assertEqual(order, [])
        for scope, error in (("all", release.Failure("Invalid profile · banks")), ("wm", old)):
            order.clear()
            with patch.object(apps, "build", side_effect=lambda name: Path(name)), \
                    patch.object(apps.profiles, "current", side_effect=error), self.assertRaises(release.Failure):
                self.apps.maintain("update", scope)
            self.assertEqual(order, [])

    def test_repair_is_local(self):
        release.enroll_signer(self.root, self.host, self.pin)
        self.apps.bar.verify_binary.return_value = {"installed": "fixture"}
        with patch.object(apps, "build") as build, patch("builtins.print"):
            self.apps.maintain("repair", "bar")
        build.assert_not_called()
        self.apps.bar.repair.assert_called_once_with()
        self.apps.bar.enable.assert_not_called()
        self.assertEqual(self.apps.wm.mock_calls, [])

    def profile_setup(self, loaded, revision):
        release.enroll_signer(self.root, self.host, self.pin)
        self.apps.wm.current.return_value = "native"
        self.apps.wm.host.loaded.return_value = True
        self.apps.bar.mac.loaded.return_value = True
        self.apps.wm.host.active.return_value = True
        self.apps.wm.host.status.side_effect = [
            {"login": {"profileRevision": loaded}}, {"held": False},
            {"active": True, "login": {"profileRevision": revision}}]
        self.apps.bar.mac.report.side_effect = [
            {"view": {"profileRevision": loaded}}, {"view": {"profileRevision": revision}}]
        return MagicMock(revision=revision)

    def test_profile_refresh_does_not_build_or_sign(self):
        candidate = self.profile_setup("a" * 64, "b" * 64)
        with patch.object(apps.profiles, "install"), patch.object(apps, "run") as run:
            run.return_value.stdout = candidate.revision.encode()
            self.apps.apply_profile("tool", candidate)
        self.assertEqual(self.apps.wm.check_refresh.call_count, 2)
        self.apps.wm.host.unload.assert_called_once_with(release.WM)
        self.apps.wm.enable.assert_called_once_with(relaunch=True)
        self.apps.bar.mac.stop.assert_called_once()
        self.apps.bar.mac.confirm.assert_called_once()
        self.apps.wm.prepare.assert_not_called()
        self.apps.bar.stage.assert_not_called()

    def test_profile_handoff_refuses_busy_login_with_old_shortcuts_intact(self):
        candidate = self.profile_setup("a" * 64, "b" * 64)
        self.apps.wm.check_refresh.side_effect = apps.wm.SessionBusy("busy")
        with patch.object(apps.profiles, "install"), patch.object(apps, "run") as run:
            run.return_value.stdout = candidate.revision.encode()
            with self.assertRaises(apps.wm.SessionBusy):
                self.apps.apply_profile("tool", candidate)
        self.apps.wm.host.unload.assert_not_called()
        self.apps.wm.enable.assert_not_called()

    def test_profile_wrong_revision_does_not_interrupt(self):
        candidate = self.profile_setup("a" * 64, "b" * 64)
        with patch.object(apps.profiles, "install"), patch.object(apps, "run") as run:
            run.return_value.stdout = b"bad"
            with self.assertRaises(release.Failure):
                self.apps.apply_profile("tool", candidate)
        self.apps.wm.host.unload.assert_not_called()
        self.apps.bar.mac.stop.assert_not_called()

    def test_profile_repeat_does_not_restart(self):
        candidate = self.profile_setup("a" * 64, "a" * 64)
        self.apps.wm.host.status.side_effect = None
        self.apps.wm.host.status.return_value = {
            "active": True, "login": {"profileRevision": candidate.revision}}
        with patch.object(apps.profiles, "install"), patch.object(apps, "run") as run:
            run.return_value.stdout = candidate.revision.encode()
            self.apps.apply_profile("tool", candidate)
        self.apps.wm.host.unload.assert_not_called()
        self.apps.bar.mac.stop.assert_not_called()

    def test_on_demand_apps_must_read_the_profile(self):
        revision = "b" * 64
        for name in ("capture", "settings", "files", "media"):
            item = MagicMock(app=Path("/fixture"), binary=Path(name))
            item.enrolled.return_value = name not in ("capture", "media")
            setattr(self.apps, name, item)
        answers = {"settings": revision.encode() + b"\n", "files": b"Halcyon Files needs an installed desktop profile.\n"}
        with patch.object(apps, "run", side_effect=lambda binary, *_, **__: MagicMock(stdout=answers[Path(binary).name])):
            self.assertEqual(self.apps.unreadable(revision), ["files"])
            answers["files"] = answers["settings"]
            self.assertEqual(self.apps.unreadable(revision), [])

    def test_specific_targets_only(self):
        for argv in [[], ["repair"], ["update", "/tmp/bad"], ["sign", "bar"],
                     ["enroll", "bar"], ["update", "wm", "extra"], ["profile", "install", "elsewhere"]]:
            with self.assertRaises(SystemExit):
                apps.main(argv)


if __name__ == "__main__":
    unittest.main()
