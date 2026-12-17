"""Exercise Files' actual release path with a test signing identity."""
import os
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch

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

    def test_dispatch(self):
        with patch.object(apps.Apps, "maintain") as maintain:
            apps.main(["install", "files"])
            maintain.assert_called_once_with("install", "files")
        with patch.object(files.Install, "command") as request:
            apps.main(["files", "folder-default"])
            request.assert_called_once_with(["folder-default"])


if __name__ == "__main__":
    os.umask(0o077)
    unittest.main()
