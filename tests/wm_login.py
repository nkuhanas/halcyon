"""Drive the actual installer against private files and a strict fake launchd."""
from io import StringIO
from pathlib import Path
import plistlib
import tempfile
import sys
import unittest
from unittest.mock import MagicMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import wm_login as wm


class Fixtures:
    def __init__(self):
        self.registered = False
        self.owner = "enabled"
        self.history = []
        self.fail = None

    def verify(self, file):
        if not file.exists():
            raise wm.Failure("missing executable")

    def certificate(self):
        if self.fail == "missing":
            raise wm.Failure("missing local certificate")
        return b"second" if self.fail == "rotated" else b"first"

    def sign(self, app, certificate):
        self.verify(app / wm.BINARY)
        if certificate:
            self.history.append("local")
            if self.fail == "signature":
                raise wm.Failure("signature failed")

    def check_signer(self, app, pin):
        if pin != wm.digest(b"first") or (self.fail == "wrong-key" and app.parent.name.startswith(".halcyon-")):
            raise wm.Failure("certificate mismatch")

    def stage(self, binary):
        self.history.append("rehearse")
        if self.fail == "stage":
            raise wm.Failure("not ready")

    def probe(self, path):
        record = plistlib.loads(path.read_bytes())
        assert record["Label"] == wm.CHECK and record["ProgramArguments"][1] == "login-check"
        assert "KeepAlive" not in record and path.parent.name.startswith("preflight-")
        self.history.append("check")
        if self.fail == "permission":
            raise wm.Failure("denied")

    def status(self, binary):
        return {"state": "clean" if self.owner == "enabled" else "armed", "incumbent": self.owner}

    def loaded(self, label):
        assert label == wm.LABEL
        return self.registered

    def load(self, file):
        assert not self.registered
        record = plistlib.loads(file.read_bytes())
        assert record["RunAtLoad"] and record["LimitLoadToSessionType"] == "Aqua" and "KeepAlive" not in record
        if record["ProgramArguments"] == ["/usr/bin/open", "-gj", wm.VENDOR]:
            assert self.owner == "enabled"
            self.history.append("compatibility")
        else:
            assert record["ProgramArguments"][1:] == ["login"] and self.owner == "enabled"
            self.history.append("login")
            if self.fail == "bootstrap":
                raise wm.Failure("job failed")
            self.owner = "disabled"
        self.registered = True

    def unload(self, label):
        assert self.registered and label == wm.LABEL and self.owner == "enabled"
        self.history.append("unload")
        self.registered = False

    def active(self, binary, bar):
        if self.fail == "rail":
            raise wm.Failure("no authenticated rail")
        return self.owner == "disabled"

    def restore(self, binary):
        assert self.owner == "disabled"
        self.history.append("return")
        self.owner = "enabled"


class LoginTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        home = Path(scratch.name)
        self.host = Fixtures()
        target = self.target = wm.Install(home, self.host)
        target.app.parent.mkdir()
        target.agents.mkdir(parents=True)
        target.root.parent.mkdir(parents=True, mode=0o700)
        target.conf.parent.mkdir(parents=True)
        target.conf.write_text("start-at-login = false\n")
        bar = target.root.parent / "Bar/releases" / wm.digest(b"bar") / "halcyon-bar"
        bar.parent.mkdir(parents=True)
        bar.write_bytes(b"bar")
        (target.agents / "io.halcyon.bar.plist").write_bytes(
            plistlib.dumps({"ProgramArguments": [str(bar), "login"]}))
        self.source = home / "release"
        self.source.write_bytes(b"first")
        with target.lock():
            target.prepare(self.source)

    def test_changed_release_accessibility(self):
        host = MagicMock()
        host.domain = "gui/fixture"
        host.loaded.side_effect = [False, True]
        with patch.object(wm, "run") as command:
            command.return_value.stdout = b"\tlast exit code = 77: EX_NOPERM\n"
            with self.assertRaisesRegex(wm.Failure, "same-certificate updates.*Only for a changed identity"
                                                   ".*remove the old Halcyon WM row.*login-check"):
                wm.Host.probe(host, "fixture.plist")
            command.assert_called_once_with(wm.CTL, "print", host.domain + "/" + wm.CHECK)
        host.unload.assert_called_once_with(wm.CHECK)

    def test_switch_and_return(self):
        t = self.target
        self.assertFalse(t.agent.exists())
        t.enable()
        self.assertEqual(t.current(), "native")
        self.assertEqual(self.host.history, ["check", "rehearse", "login"])
        t.enable()
        self.assertEqual(self.host.history, ["check", "rehearse", "login"])
        t.rollback()
        self.assertEqual(t.current(), "backup")
        self.assertEqual(self.host.history[-3:], ["return", "unload", "compatibility"])
        t.enable()
        self.assertEqual(self.host.owner, "disabled")

    def test_ineligible(self):
        for cause in ["permission", "stage"]:
            self.host.fail = cause
            with self.assertRaises(wm.Failure):
                self.target.enable()
            self.assertFalse(self.target.agent.exists())
            self.assertFalse(self.host.registered)
        self.host.fail = None
        self.target.conf.write_text("start-at-login = true\n")
        with self.assertRaises(wm.Failure):
            self.target.enable()
        self.assertEqual(self.host.owner, "enabled")

    def test_bootstrap_fault(self):
        self.host.fail = "bootstrap"
        with self.assertRaises(wm.Failure):
            self.target.enable()
        self.assertEqual(self.target.current(), "backup")
        self.assertEqual(self.host.owner, "enabled")

    def test_rail_fault(self):
        self.host.fail = "rail"
        with self.assertRaises(wm.Failure):
            self.target.enable()
        self.assertEqual(self.target.current(), "backup")
        self.assertEqual(self.host.history[-3:], ["return", "unload", "compatibility"])

    def test_pinned_upgrades(self):
        t = self.target
        self.assertNotIn("signer", t.verify())
        # The initial migration must sign even when the source is identical.
        t.prepare(self.source, local_signing=True)
        self.assertEqual(self.host.history, ["local"])
        self.assertEqual(t.verify()["signer"], wm.digest(b"first"))
        t.prepare(self.source)
        self.assertEqual(self.host.history, ["local"])
        self.source.write_bytes(b"next version")
        prior = t.manifest.read_bytes()
        for fault in ("rotated", "missing", "signature", "wrong-key"):
            self.host.fail = fault
            with self.assertRaises(wm.Failure):
                t.prepare(self.source)
            self.assertEqual(t.manifest.read_bytes(), prior)
            self.assertEqual(t.binary.read_bytes(), b"first")
        self.host.fail = None
        t.prepare(self.source)
        self.assertEqual(t.binary.read_bytes(), b"next version")
        self.assertEqual(t.verify()["signer"], wm.digest(b"first"))
        t.enable()
        self.source.write_bytes(b"third")
        with self.assertRaises(wm.Failure):
            t.prepare(self.source, local_signing=True)
        self.assertEqual(t.binary.read_bytes(), b"next version")

    def test_failed_signing_never_downgrades(self):
        with patch.object(wm, "run", side_effect=wm.Failure("denied")) as command, \
                patch.object(sys, "stderr", new_callable=StringIO) as warning:
            with self.assertRaisesRegex(wm.Failure, "installed app is unchanged"):
                wm.Host().sign(self.source, b"local")
            self.assertIn(wm.LOCAL, warning.getvalue())
            self.assertEqual(command.call_count, 1)
            self.assertIn("--keychain", command.call_args.args)
            self.assertNotIn("-", command.call_args.args)
            self.assertEqual(command.call_args.kwargs["timeout"], 300)

    def test_ambiguous_certificate(self):
        certificate = b"-----BEGIN CERTIFICATE-----\nQQ==\n-----END CERTIFICATE-----\n"
        with patch.object(wm, "run") as command:
            command.return_value.stdout = certificate
            self.assertEqual(wm.Host().certificate(), b"A")
            command.return_value.stdout = 2 * certificate
            with self.assertRaises(wm.Failure):
                wm.Host().certificate()

    def test_release_and_lock(self):
        t = self.target
        with t.lock(), self.assertRaises(wm.Failure), t.lock():
            self.fail()
        t.prepare(self.source)
        self.source.write_bytes(b"replacement")
        t.prepare(self.source)
        t.enable()
        self.source.write_bytes(b"third")
        with self.assertRaises(wm.Failure):
            t.prepare(self.source)
        self.assertEqual(t.binary.read_bytes(), b"replacement")
        t.binary.write_bytes(b"tampered")
        with self.assertRaises(wm.Failure):
            t.verify()

    def test_reject_foreign_files(self):
        t = self.target
        t.agent.symlink_to(self.source)
        with self.assertRaises(wm.Failure):
            t.enable()
        t.agent.unlink()
        t.agent.write_bytes(b"someone else's job")
        with self.assertRaises(wm.Failure):
            t.enable()
        self.assertEqual(t.agent.read_bytes(), b"someone else's job")
        self.assertEqual(self.host.history, [])


if __name__ == "__main__":
    unittest.main()
