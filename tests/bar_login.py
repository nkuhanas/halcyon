"""Run the real cutover and recovery code on temporary files and a fake launchd."""
import contextlib
import io
from pathlib import Path
import plistlib
import sys
import json
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bar_login import Failure, Install, Mac, NATIVE, PREVIOUS
from personal_release import digest, enroll_signer, shared_pin


class Host:
    def __init__(self):
        self.owner = None
        self.reject = None
        self.history = []

    def loaded(self, label):
        return self.owner == label

    def running(self, name):
        return {NATIVE: "halcyon-bar", PREVIOUS: "sketchybar"}.get(self.owner) == name

    def verify(self, binary):
        if not binary.read_bytes().startswith(b"signed"):
            raise Failure("unverified")

    def fail_once(self, point):
        if self.reject == point:
            self.reject = None
            raise Failure("injected " + point)

    def preflight(self, binary):
        self.fail_once("preflight")

    def certificate(self):
        return b"rotated" if self.reject == "wrong-key" else b"local certificate"

    def sign(self, binary, certificate):
        self.fail_once("sign")
        self.history.append(("sign", NATIVE))
        binary.write_bytes(binary.read_bytes() + b" signed-as-bar")

    def check_signer(self, binary, pin):
        if pin != digest(b"local certificate") or not binary.read_bytes().endswith(b" signed-as-bar"):
            raise Failure("wrong signer or application")
        self.fail_once("check")

    def load(self, path):
        assert not self.owner, "overlapping bars"
        self.fail_once("bootstrap")
        self.owner = plistlib.loads(path.read_bytes())["Label"]
        self.history.append(("load", self.owner))
        self.fail_once("after bootstrap")

    def stop(self, binary):
        label = NATIVE
        if self.owner:
            assert self.owner == label
            self.history.append(("stop", self.owner))
            self.owner = None
        self.fail_once("after stop")

    def confirm(self, binary):
        assert self.owner == NATIVE
        self.fail_once("presentation")


class Login(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        (self.home / "Library" / "Application Support").mkdir(parents=True)
        self.host = Host()
        self.cut = Install(self.home, self.host)
        self.source = self.home / "source"
        self.source.write_bytes(b"signed release 1")
        with self.cut.exclusive():
            self.binary = self.cut.stage(self.source)
        redirects = contextlib.ExitStack()
        self.addCleanup(redirects.close)
        redirects.enter_context(contextlib.redirect_stderr(io.StringIO()))

    def native(self):
        self.assertFalse(self.cut.previous.exists())
        self.assertEqual(self.host.owner, NATIVE)
        self.assertEqual(self.cut.installed(), self.binary)
        for removed in ["prior-login.plist", "prior.sha256", "recover.py"]:
            self.assertFalse((self.cut.root / removed).exists())
        profile = plistlib.loads(self.cut.native.read_bytes())
        self.assertEqual(profile["ProgramArguments"], [str(self.binary), "login"])
        self.assertEqual(profile["KeepAlive"], {"SuccessfulExit": False})
        self.assertEqual(profile["LimitLoadToSessionType"], "Aqua")
        self.assertNotIn("EnvironmentVariables", profile)

    def test_idempotent(self):
        for _ in range(2):
            self.cut.enable(self.binary)
            self.native()
        self.assertEqual(self.host.history, [("load", NATIVE)])
        self.assertFalse(hasattr(self.cut, "rollback"))

    def test_preflight_has_no_effect(self):
        self.host.reject = "preflight"
        with self.assertRaises(Failure):
            self.cut.stage(self.source)
        self.assertEqual(self.host.history, [])

    def test_pin_and_no_downgrade(self):
        self.cut.enable(self.binary)
        root = self.cut.root.parent
        pin = digest(self.host.certificate())
        before = self.binary.read_bytes()
        for fault in ("sign", "check", "preflight", "wrong-key"):
            self.host.reject = fault
            with self.assertRaises(Failure):
                self.cut.stage(self.binary, pending_pin=pin)
            self.assertIsNone(shared_pin(root))
            self.native()
        self.host.reject = None
        signed = self.cut.stage(self.binary, pending_pin=pin)
        self.assertEqual(self.binary.read_bytes(), before)
        enroll_signer(root, self.host, pin)
        self.cut.enable(signed)
        self.assertEqual(self.cut.installed(), signed)
        # Same source, no new signing, no restart. Repair is idempotent too.
        prior = self.host.history[:]
        self.cut.enable(self.cut.stage(self.source))
        self.cut.repair()
        self.assertEqual(self.host.history, prior)
        receipt = signed.parent / "release.json"
        record = json.loads(receipt.read_bytes())
        self.assertEqual(record["source"], digest(before))
        for key in ("signer", "installed", "identifier", "source"):
            receipt.write_text(json.dumps({**record, key: "wrong"}))
            with self.assertRaises(Failure):
                self.cut.verify_binary(signed)
        receipt.write_text(json.dumps(record))
        (root / "local-signing.json").unlink()
        with self.assertRaises(Failure):
            self.cut.stage(self.source)
        self.assertEqual(self.host.history, prior)

    def test_verified_pages_or_explicit_absence(self):
        view = dict(panels=1, confirmed=1, banks=0, freshCounts=0, nativeWM=False, ownsFocus=False,
                    sleeping=False, displayGuard="normal", draws=1)
        row = dict(view=view, mode="login", state="active", checkedSecondsAgo=1)
        self.assertTrue(Mac.ready(row, writer=False))
        self.assertFalse(Mac.ready(row, writer=True))
        view.update(banks=1, freshCounts=1)
        self.assertFalse(Mac.ready(row, writer=False))
        view.update(nativeWM=True)
        self.assertTrue(Mac.ready(row, writer=True))
        view.update(panels=2, confirmed=2)
        self.assertFalse(Mac.ready(row, writer=True))
        view.update(banks=2, freshCounts=2)
        self.assertTrue(Mac.ready(row, writer=True))
        view.update(freshCounts=1)
        self.assertFalse(Mac.ready(row, writer=True))

    def test_failed_native_upgrade(self):
        self.cut.enable(self.binary)
        self.assertFalse(hasattr(self.cut, "restore"))
        for point in ["after stop", "bootstrap", "after bootstrap", "presentation"]:
            with self.subTest(point=point):
                old = self.cut.installed()
                self.source.write_bytes(b"signed upgrade " + point.encode())
                second = self.cut.stage(self.source)
                self.host.reject = point
                with self.assertRaises(Failure):
                    self.cut.enable(second)
                # Never launch the old executable. Only failure before
                # publication leaves its original plist on disk.
                self.assertEqual(self.cut.installed(), old if point == "after stop" else second)
                if point in ("after stop", "bootstrap"):
                    self.assertIsNone(self.host.owner)
                self.cut.enable(second)
                self.assertEqual(self.cut.installed(), second)
                self.assertEqual(self.host.owner, NATIVE)
        self.assertTrue(all(label == NATIVE for _, label in self.host.history))

    def test_refuse_changed_plist_and_unsafe_paths(self):
        with self.cut.exclusive():
            with self.assertRaises(Failure):
                with self.cut.exclusive():
                    self.fail("second installer")
        self.cut.native.write_bytes(plistlib.dumps({"Label": NATIVE, "ProgramArguments": ["/tmp/lookalike"]}))
        with self.assertRaises(Failure):
            self.cut.enable(self.binary)
        self.cut.native.unlink()
        self.cut.native.symlink_to(self.source)
        with self.assertRaises(Failure):
            self.cut.enable(self.binary)
        self.assertEqual(self.host.history, [])

    def test_predecessor_is_never_managed(self):
        self.host.owner = PREVIOUS
        with self.assertRaises(Failure):
            self.cut.enable(self.binary)
        self.host.owner = None
        self.cut.previous.write_bytes(b"not our service")
        with self.assertRaises(Failure):
            self.cut.enable(self.binary)
        self.assertEqual(self.cut.previous.read_bytes(), b"not our service")
        self.assertEqual(self.host.history, [])


if __name__ == "__main__":
    unittest.main()
