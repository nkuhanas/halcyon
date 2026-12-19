"""Exercise Files' actual release path with a test signing identity."""
import os
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import apps
import bundle_release
import files_release as files
import personal_release as release


class Host:
    identifier = release.FILES

    def certificate(self):
        return b"test-files"

    def sign(self, path, cert):
        release.require(cert == self.certificate(), "signer")
        binary = path / files.Install.binary
        image = binary.read_bytes() + b"-signed"
        release.put(binary, image, 0o700)
        seal = path / bundle_release.SEAL
        seal.parent.mkdir(mode=0o700)
        release.put(seal, release.digest(image).encode())

    def verify(self, path):
        if path.is_dir():
            binary = (path / files.Install.binary).read_bytes()
            release.require((path / bundle_release.SEAL).read_text() == release.digest(binary), "seal")

    def check_signer(self, path, pin):
        release.require(pin == release.digest(self.certificate()), "identity")

    def preflight(self, binary):
        release.require(binary.name == "halcyon-files", "binary name")


class FileRelease(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        home = Path(temp.name)
        self.install = files.Install(home, Host())
        self.install.app.parent.mkdir(mode=0o700)
        self.install.root.parent.mkdir(mode=0o700, parents=True)
        release.enroll_signer(self.install.root.parent, self.install.host, release.digest(self.install.host.certificate()))
        self.image = self.install.app / self.install.binary
        self.source = home / self.image.name
        release.put(self.source, b"first", 0o700)

    def test_no_implicit_association(self):
        with patch.object(files, "run") as commands:
            self.install.maintain("install", self.source)
            self.assertEqual(self.image.read_bytes(), b"first-signed")
            release.put(self.source, b"second", 0o700)
            self.install.maintain("update", self.source)
            self.image.unlink()
            self.install.maintain("repair")
            self.assertEqual(self.image.read_bytes(), b"second-signed")
            commands.assert_not_called()
        self.assertFalse((self.source.parent / "Library/LaunchAgents").exists())
        info = plistlib.loads((self.install.app / "Contents/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleIdentifier"], release.FILES)
        self.assertEqual(info["CFBundleDocumentTypes"], [{"CFBundleTypeName": "Folder", "CFBundleTypeRole": "Viewer",
                                                         "LSHandlerRank": "Alternate", "LSItemContentTypes": ["public.folder"]}])
        self.assertNotIn("CFBundleURLTypes", info)
        self.assertEqual(info["NSServices"][0]["NSSendTypes"], ["public.file-url"])

    def test_allowlist(self):
        self.install.maintain("install", self.source)
        for args in (["status", "--other"], ["host", "home"], ["browse", "relative"],
                     ["reveal", "https://example.invalid"], ["folder-default", "public.data"],
                     ["theme", "custom"], ["terminal", "/bin/sh"]):
            with self.assertRaises(release.Failure):
                self.install.command(args)
        with patch.object(files, "run") as commands:
            commands.return_value.returncode = 0
            commands.return_value.stdout = b"fake Files response"
            self.install.command(["reveal", "/one example, 凪", "--json"])
            self.assertEqual(commands.call_args.args, (str(self.image), "reveal", "/one example, 凪", "--json"))
            commands.reset_mock()
            self.image.write_bytes(b"unsigned")
            with self.assertRaises(release.Failure):
                self.install.command(["folder-default"])
            commands.assert_not_called()

    def test_handlers(self):
        self.install.maintain("install", self.source)
        plan = b'{"version": 1}'
        binary = str(self.image)

        def outcome(check, applied=0):
            def run(*args, **options):
                self.assertEqual(options.get("data"), plan if args[0] == binary else None)
                code = check if args[1:] == ("handlers",) else applied if args[0] == binary else 0
                return MagicMock(returncode=code, stdout=b"fake")
            return run

        with patch.object(files, "run", side_effect=outcome(1)) as commands, patch("builtins.print"):
            with self.assertRaises(SystemExit):
                self.install.handlers(plan, apply=False)
            self.assertEqual(commands.call_count, 1)
            commands.side_effect = outcome(0)
            self.install.handlers(plan, apply=True)
            self.assertEqual(commands.call_count, 2)  # already current, so no backup or change
            commands.reset_mock()
            commands.side_effect = outcome(1)
            self.install.handlers(plan, apply=True)
            calls = [call.args[:3] for call in commands.call_args_list]
            self.assertEqual(calls[0], (binary, "handlers"))
            self.assertEqual(calls[1][:2], ("/usr/bin/defaults", "export"))
            self.assertEqual(calls[2], (binary, "handlers", "--apply"))
            self.image.write_bytes(b"unsigned")
            commands.reset_mock()
            with self.assertRaises(release.Failure):
                self.install.handlers(plan, apply=True)
            commands.assert_not_called()

    def test_dispatch(self):
        with patch.object(apps.Apps, "maintain") as maintain:
            apps.main(["install", "files"])
            maintain.assert_called_once_with("install", "files")
        with patch.object(files.Install, "command") as request:
            apps.main(["files", "folder-default"])
            request.assert_called_once_with(["folder-default"])
        with patch.object(files.Install, "handlers") as request:
            apps.main(["files", "handlers", "check", str(self.source.resolve())])
            request.assert_called_once_with(b"first", False)
            with self.assertRaises(release.Failure):  # apply reads only the private plan
                apps.main(["files", "handlers", "apply", str(self.source.resolve())])
            request.assert_called_once()


if __name__ == "__main__":
    os.umask(0o077)
    unittest.main()
