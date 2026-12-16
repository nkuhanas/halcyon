"""Run the real cutover and recovery code on temporary files and a fake launchd."""
import contextlib
import io
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bar_login import Failure, Install, LEGACY_BIN, NATIVE, PREVIOUS, put


class Host:
    def __init__(self):
        self.owner = PREVIOUS
        self.reject = None
        self.history = []
        self.backup_present = True

    def loaded(self, label):
        return self.owner == label

    def running(self, name):
        return {NATIVE: "halcyon-bar", PREVIOUS: "sketchybar"}.get(self.owner) == name

    def verify(self, binary):
        if not binary.read_bytes().startswith(b"signed"):
            raise Failure("unverified")

    def legacy_available(self):
        return self.backup_present

    def fail_once(self, point):
        if self.reject == point:
            self.reject = None
            raise Failure("injected " + point)

    def preflight(self, binary):
        self.fail_once("preflight")

    def load(self, path):
        assert not self.owner, "overlapping bars"
        self.fail_once("bootstrap")
        self.owner = plistlib.loads(path.read_bytes())["Label"]
        self.history.append(("load", self.owner))
        self.fail_once("after bootstrap")

    def stop(self, label, binary):
        if self.owner:
            assert self.owner == label
            self.history.append(("stop", self.owner))
            self.owner = None
        self.fail_once("after stop")

    def confirm(self, binary):
        assert self.owner == NATIVE
        self.fail_once("presentation")

    def confirm_previous(self):
        assert self.owner == PREVIOUS
        self.fail_once("restore")


class Login(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        (self.home / "Library" / "Application Support").mkdir(parents=True)
        self.host = Host()
        self.cut = Install(self.home, self.host)
        self.original = plistlib.dumps(dict(Label=PREVIOUS, ProgramArguments=[LEGACY_BIN],
                                            RunAtLoad=True, KeepAlive=True, Extra="preserve"))
        self.source = self.home / "source"
        self.source.write_bytes(b"signed release 1")
        with self.cut.exclusive():
            put(self.cut.previous, self.original)
            self.binary = self.cut.stage(self.source)
        redirects = contextlib.ExitStack()
        self.addCleanup(redirects.close)
        redirects.enter_context(contextlib.redirect_stderr(io.StringIO()))

    def previous(self):
        self.assertFalse(self.cut.native.exists())
        self.assertEqual(self.host.owner, PREVIOUS)
        self.assertEqual(self.cut.previous.read_bytes(), self.original)

    def native(self):
        self.assertFalse(self.cut.previous.exists())
        self.assertEqual(self.host.owner, NATIVE)
        self.assertEqual(self.cut.installed(), self.binary)
        self.assertEqual(self.cut.backup.read_bytes(), self.original)
        self.assertEqual(self.cut.backup.stat().st_mode & 0o777, 0o600)
        profile = plistlib.loads(self.cut.native.read_bytes())
        self.assertEqual(profile["ProgramArguments"], [str(self.binary), "login"])
        self.assertEqual(profile["KeepAlive"], {"SuccessfulExit": False})
        self.assertEqual(profile["LimitLoadToSessionType"], "Aqua")
        self.assertNotIn("EnvironmentVariables", profile)

    def test_idempotent_and_byte_exact(self):
        self.previous()
        for _ in range(2):
            self.cut.enable(self.binary)
            self.native()
        self.assertEqual(len(self.host.history), 2)
        for _ in range(2):
            self.cut.rollback()
            self.previous()
        self.assertEqual(len(self.host.history), 4)
        self.cut.enable(self.binary)
        self.native()

    def test_failure_before_and_after_switch(self):
        self.host.reject = "preflight"
        with self.assertRaises(Failure):
            self.cut.stage(self.source)
        self.previous()
        self.assertEqual(self.host.history, [])
        for point in ["after stop", "bootstrap", "after bootstrap", "presentation"]:
            with self.subTest(point=point):
                self.host.reject = point
                with self.assertRaises(Failure):
                    self.cut.enable(self.binary)
                self.previous()

    def test_revert_failed_upgrade_to_last_native(self):
        self.cut.enable(self.binary)
        self.source.write_bytes(b"signed release 2")
        second = self.cut.stage(self.source)
        self.host.reject = "presentation"
        with self.assertRaises(Failure):
            self.cut.enable(second)
        self.native()
        self.cut.enable(second)
        self.assertEqual(self.cut.installed(), second)
        self.cut.rollback()
        self.previous()

    def test_failed_handback_returns_to_native(self):
        self.cut.enable(self.binary)
        self.host.reject = "restore"
        with self.assertRaises(Failure):
            self.cut.rollback()
        self.native()

    def test_refuse_missing_or_changed_backup_before_stop(self):
        self.cut.enable(self.binary)
        self.host.backup_present = False
        with self.assertRaises(Failure):
            self.cut.rollback()
        self.native()
        self.host.backup_present = True
        self.cut.checksum.write_text("changed")
        with self.assertRaises(Failure):
            self.cut.rollback()
        self.native()
        self.assertEqual(len(self.host.history), 2)

    def test_independent_recovery_with_broken_release(self):
        self.cut.enable(self.binary)
        self.binary.unlink()
        self.cut.rollback()
        self.previous()

    def test_refuse_changed_plist_and_unsafe_paths(self):
        with self.cut.exclusive():
            with self.assertRaises(Failure):
                with self.cut.exclusive():
                    self.fail("second installer")
        self.cut.previous.write_bytes(plistlib.dumps({"Label": PREVIOUS, "ProgramArguments": ["/tmp/lookalike"]}))
        with self.assertRaises(Failure):
            self.cut.enable(self.binary)
        self.cut.previous.unlink()
        self.cut.previous.symlink_to(self.source)
        with self.assertRaises(Failure):
            self.cut.enable(self.binary)
        self.assertEqual(self.host.history, [])

    def test_fresh_install_never_requires_previous(self):
        self.cut.previous.unlink()
        self.host.owner = None
        self.host.backup_present = False
        self.cut.enable(self.binary)
        self.assertEqual(self.host.owner, NATIVE)
        self.assertFalse(self.cut.backup.exists())
        with self.assertRaises(FileNotFoundError):
            self.cut.rollback()
        self.assertEqual(self.host.owner, NATIVE)


if __name__ == "__main__":
    unittest.main()
