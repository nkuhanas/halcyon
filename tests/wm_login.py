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
import personal_release as release


class Fixtures:
    def __init__(self):
        self.registered = False
        self.crashed = False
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

    def check_profile(self, binary, root):
        self.verify(binary)
        if self.fail == "profile":
            raise wm.Failure("profile preflight failed")

    def stage(self, binary):
        self.history.append("rehearse")
        if self.fail == "stage":
            raise wm.Failure("not ready")

    def probe(self, path):
        record = plistlib.loads(path.read_bytes())
        assert record["Label"] == wm.CHECK and record["ProgramArguments"][1] == "login-check"
        assert "KeepAlive" not in record and path.parent.name.startswith("preflight-")
        self.history.append("check")
        if self.fail == "busy" or (self.fail == "race" and not self.registered):
            raise wm.SessionBusy("temporary")
        if self.fail == "permission":
            raise wm.Failure("denied")

    def status(self, binary):
        live = self.registered and self.owner == "absent" and not self.crashed
        state = "armed" if live or self.crashed else "clean" if self.owner == "enabled" else "dormant"
        return {"state": state, "active": live, "held": live, "incumbent": self.owner}

    def start(self):
        assert self.registered
        self.crashed = False
        self.owner = "absent"
        self.history.append("relaunch")

    def loaded(self, label):
        assert label == wm.LABEL
        return self.registered

    def load(self, file):
        assert not self.registered
        record = plistlib.loads(file.read_bytes())
        assert record["RunAtLoad"] and record["LimitLoadToSessionType"] == "Aqua" and "KeepAlive" not in record
        assert record["ProgramArguments"][1:] == ["login"]
        self.history.append("login")
        if self.fail == "bootstrap":
            raise wm.Failure("job failed")
        self.owner = "absent"
        self.crashed = False
        self.registered = True

    def unload(self, label):
        assert self.registered and label == wm.LABEL and self.owner == "absent"
        self.history.append("unload")
        self.registered = False

    def active(self, binary, bar):
        if self.fail == "rail":
            raise wm.Failure("no authenticated rail")
        return self.registered and self.owner == "absent" and not self.crashed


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

    def test_one_way_switch_and_manual_reopen(self):
        t = self.target
        self.assertFalse(t.agent.exists())
        t.enable()
        self.assertEqual(t.current(), "native")
        self.assertEqual(self.host.history, ["check", "rehearse", "login"])
        t.enable()
        self.assertEqual(self.host.history, ["check", "rehearse", "login"])
        self.assertEqual(self.host.owner, "absent")
        t.enable(relaunch=True)
        self.assertEqual(self.host.history, ["check", "rehearse", "login"])
        self.host.crashed = True
        t.enable(relaunch=True)
        self.assertEqual(self.host.history[-2:], ["check", "relaunch"])
        self.assertEqual(self.host.owner, "absent")
        self.assertNotIn("unload", self.host.history)
        self.assertFalse(hasattr(t, "rollback"))

    def test_explicit_repair_waiting_for_display(self):
        self.host.owner = "absent"
        self.target.enable()
        old = self.host.status
        stalled = {"active": False, "held": False, "state": "dormant", "incumbent": "absent",
                   "login": {"shortcuts": 0, "problem": "topology", "rebinds": 10, "phase": "waiting"}}
        for changes in ({"held": True}, {"active": True}, {"incumbent": "enabled"},
                        {"state": "armed"}, {"login": dict(stalled["login"], rebinds=1)}):
            self.assertFalse(wm.waiting_for_topology(dict(stalled, **changes)))
        self.host.history.clear()
        healthy = old(self.target.binary)
        with patch.object(self.host, "status", side_effect=[stalled, stalled, healthy]):
            self.target.enable(relaunch=True)
        self.assertEqual(self.host.history, ["check"])
        self.host.history.clear()
        with patch.object(self.host, "status", side_effect=[stalled, stalled, stalled, stalled]):
            self.target.enable(relaunch=True)
        self.assertEqual(self.host.history, ["check", "unload", "login"])
        self.assertTrue(self.host.registered)

    def test_cold_login(self):
        self.host.owner = "absent"
        self.target.conf.unlink()
        self.target.enable()
        self.assertEqual(self.target.current(), "native")
        self.assertEqual(self.host.history, ["check", "login"])

    def test_reopen_after_patch(self):
        self.target.prepare(self.source, local_signing=True)
        self.target.enable()
        self.host.crashed = True
        self.source.write_bytes(b"patch")
        self.host.fail = "signature"
        with self.assertRaises(wm.Failure):
            self.target.prepare(self.source)
        self.assertTrue(self.host.registered)
        self.host.fail = None
        self.target.prepare(self.source)
        self.target.enable(relaunch=True)
        self.assertEqual(self.host.history[-3:], ["unload", "check", "login"])
        self.assertEqual(self.target.binary.read_bytes(), b"patch")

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
        self.assertEqual(self.target.current(), "native")
        self.assertEqual(self.host.owner, "enabled")

    def test_rail_fault(self):
        self.host.fail = "rail"
        with self.assertRaises(wm.Failure):
            self.target.enable()
        self.assertEqual(self.target.current(), "native")
        self.assertTrue(self.host.registered)
        self.assertEqual(self.host.owner, "absent")
        self.assertEqual(self.host.history, ["check", "rehearse", "login"])
        self.host.fail = None
        self.target.enable(relaunch=True)
        self.assertEqual(self.host.history, ["check", "rehearse", "login"])

    def test_profile_refusal_keeps_writer(self):
        t = self.target
        t.prepare(self.source, local_signing=True)
        t.enable()
        before = t.binary.read_bytes()
        self.source.write_bytes(b"second")
        self.host.fail = "profile"
        with self.assertRaises(wm.Failure):
            t.prepare(self.source, update=True)
        self.assertNotIn("unload", self.host.history)
        self.assertEqual(t.binary.read_bytes(), before)
        self.assertTrue(self.host.registered)

    def test_native_to_native_update(self):
        t = self.target
        t.prepare(self.source, local_signing=True)
        t.enable()
        self.source.write_bytes(b"second")
        self.host.fail = "wrong-key"
        with self.assertRaises(wm.Failure):
            t.prepare(self.source, update=True)
        self.assertNotIn("unload", self.host.history)
        self.host.fail = None
        t.prepare(self.source, update=True)
        t.enable(relaunch=True)
        self.assertEqual(self.host.history[-5:], ["local", "check", "unload", "check", "login"])
        self.assertEqual(self.host.history.count("rehearse"), 1)
        self.assertEqual(t.binary.read_bytes(), b"second")
        self.assertEqual(t.current(), "native")

    def test_moonlight_before_or_during_signed_refresh(self):
        t = self.target
        t.prepare(self.source, local_signing=True)
        t.enable()
        first = t.binary.read_bytes()
        self.source.write_bytes(b"second")
        self.host.fail = "busy"
        with self.assertRaises(wm.SessionBusy):
            t.prepare(self.source, update=True)
        self.assertTrue(self.host.registered)
        self.assertNotIn("unload", self.host.history)
        self.assertEqual(first, t.binary.read_bytes())

        # The old writer successfully preflights and leaves, then the
        # stream gains foreground while the new job is checked.
        self.host.fail = "race"
        t.prepare(self.source, update=True)
        t.enable(relaunch=True)
        self.assertEqual(self.host.history[-5:], ["local", "check", "unload", "check", "login"])
        self.assertTrue(self.host.registered)
        self.assertEqual(t.binary.read_bytes(), b"second")
        self.assertEqual(self.host.history.count("rehearse"), 1)

    def test_busy_is_not_a_permission_or_first_login_exception(self):
        host = MagicMock()
        host.domain = "gui/fixture"
        host.loaded.side_effect = [False, True]
        with patch.object(wm, "run") as command:
            command.return_value.stdout = b"last exit code = 75: EX_TEMPFAIL\n"
            with self.assertRaises(wm.SessionBusy):
                wm.Host.probe(host, "fixture.plist")
        host.unload.assert_called_once_with(wm.CHECK)
        self.host.fail = "busy"
        with self.assertRaises(wm.SessionBusy):
            self.target.enable()
        self.assertFalse(self.host.registered)
        self.host.fail = None
        self.target.enable()
        self.host.unload(wm.LABEL)
        self.host.fail = "permission"
        with self.assertRaisesRegex(wm.Failure, "denied"):
            self.target.enable(relaunch=True)
        self.assertFalse(self.host.registered)
        self.host.owner = "enabled"
        self.host.fail = "busy"
        with self.assertRaises(wm.SessionBusy):
            self.target.enable(relaunch=True)
        self.assertFalse(self.host.registered)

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
        with patch.object(release, "run", side_effect=wm.Failure("denied")) as command, \
                patch.object(sys, "stderr", new_callable=StringIO) as warning:
            with self.assertRaisesRegex(wm.Failure, "installed app is unchanged"):
                wm.Host().sign(self.source, b"local")
            self.assertNotIn(release.LOCAL, warning.getvalue())
            self.assertEqual(command.call_count, 1)
            self.assertIn("--keychain", command.call_args.args)
            self.assertNotIn("-", command.call_args.args)
            self.assertEqual(command.call_args.kwargs["timeout"], 300)

    def test_ambiguous_certificate(self):
        certificate = b"-----BEGIN CERTIFICATE-----\nQQ==\n-----END CERTIFICATE-----\n"
        with patch.object(release, "run") as command:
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
