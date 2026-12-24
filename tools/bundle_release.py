"""Shared staging, signing, integrity checks and repair for the suite’s single-executable bundles."""
import contextlib
import fcntl
import os
from pathlib import Path
import plistlib
import stat
import tempfile

from personal_release import (Failure, checked, digest, private_dir,
                              put, require, shared_pin, signing_certificate)

INFO = Path("Contents/Info.plist")
SEAL = Path("Contents/_CodeSignature/CodeResources")
LIMIT = 32 << 20


class Install:
    name: str
    binary: Path
    info: staticmethod

    def __init__(self, home, host):
        self.host = host
        self.app = home / "Applications" / f"Halcyon {self.name}.app"
        self.root = home / "Library/Application Support/Halcyon" / self.name
        # One current signed image, stored as data, not a second launchable bundle.
        self.receipt = self.root / "installation.plist"

    def enrolled(self):
        return os.path.lexists(self.receipt) or os.path.lexists(self.app)

    @contextlib.contextmanager
    def exclusive(self):
        private_dir(self.root.parent)
        private_dir(self.root)
        checked(self.app.parent, directory=True)
        fd = os.open(self.root / "release.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
        try:
            meta = os.fstat(fd)
            require(stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid()
                    and not meta.st_mode & 0o077 and meta.st_nlink == 1, "Unsafe bundle lease")
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as error:
                raise Failure("Close the app before updating") from error
            yield
        finally:
            os.close(fd)

    def read(self):
        checked(self.root, directory=True)
        record = plistlib.loads(checked(self.receipt, limit=LIMIT + (1 << 20)).read_bytes())
        require(isinstance(record, dict) and set(record) == {"version", "signer", "source", "installed", "binary", "seal"}
                and record["version"] == 1 and isinstance(record["binary"], bytes)
                and isinstance(record["seal"], bytes) and 0 < len(record["seal"]) <= 1 << 20
                and 0 < len(record["binary"]) <= LIMIT and digest(record["binary"]) == record["installed"]
                and record["signer"] and shared_pin(self.root.parent) == record["signer"],
                "Invalid bundle release receipt")
        return record

    def structure(self, app, partial=False, replacing=False):
        checked(app, directory=True)
        expected = {self.binary, SEAL, INFO}
        directories = {p for file in expected for p in file.parents if p != Path(".")}
        for path in app.rglob("*"):
            key = path.relative_to(app)
            require(key in directories or key in expected, "Unrecognized item in bundle app")
            if key in directories:
                checked(path, directory=True)
            elif partial:
                s = path.lstat()
                require(stat.S_ISREG(s.st_mode) and s.st_nlink == 1 and s.st_uid == os.getuid(),
                        "Unsafe repair target")
            else:
                checked(path, limit=LIMIT)
        if not partial:
            for file in expected:
                checked(app / file, limit=LIMIT)
            # An update may change the property list. The signature, checked in validate, still covers the installed one.
            require(replacing or (app / INFO).read_bytes() == self.info(), "Unexpected bundle identity")

    def validate(self, app, record, replacing=False):
        self.structure(app, replacing=replacing)
        require((app / self.binary).read_bytes() == record["binary"] and (app / SEAL).read_bytes() == record["seal"],
                "Bundle differs from its signed receipt")
        self.host.verify(app)
        self.host.check_signer(app, record["signer"])

    def verify(self, replacing=False):
        record = self.read()
        self.validate(self.app, record, replacing)
        return record

    def maintain(self, operation, source=None):
        with self.exclusive():
            pin = shared_pin(self.root.parent)
            require(pin, "First enroll the existing Halcyon signing key")
            prior = None
            if operation == "install":
                require(not self.enrolled(), "App already exists. Use update or repair.")
            elif operation == "update":
                prior = self.verify(replacing=True)
            elif operation == "repair":
                prior = self.read()
                if os.path.lexists(self.app):
                    self.structure(self.app, partial=True)
            else:
                raise Failure("Unknown bundle operation")

            with tempfile.TemporaryDirectory(dir=self.app.parent, prefix=".staged-") as folder:
                staged = Path(folder) / self.app.name
                (staged / self.binary).parent.mkdir(mode=0o700, parents=True)
                put(staged / INFO, self.info())
                if operation == "repair":
                    record = prior
                    put(staged / self.binary, prior["binary"], 0o700)
                    (staged / SEAL).parent.mkdir(mode=0o700)
                    put(staged / SEAL, prior["seal"])
                else:
                    self.host.verify(source)
                    data = checked(source, limit=LIMIT).read_bytes()
                    if prior and digest(data) == prior["source"] and (self.app / INFO).read_bytes() == self.info():
                        self.host.preflight(self.app / self.binary)
                        return prior
                    put(staged / self.binary, data, 0o700)
                    self.host.sign(staged, signing_certificate(self.host, pin))
                    image = checked(staged / self.binary, limit=LIMIT).read_bytes()
                    record = {"version": 1, "source": digest(data), "installed": digest(image), "signer": pin,
                              "binary": image, "seal": checked(staged / SEAL).read_bytes()}
                self.validate(staged, record)
                self.host.preflight(staged / self.binary)
                self.replace(staged, record, operation != "repair")
                return record

    def replace(self, staged, record, write_receipt):
        self.publish(staged, record, write_receipt)

    def publish(self, staged, record, write_receipt):
        saved = staged.parent / "previous"
        temp = self.root / "installation.next"
        old = self.root / "installation.previous"
        require(not os.path.lexists(old) and not os.path.lexists(temp),
                "Unfinished bundle installation. Inspect the receipt before retrying.")
        if write_receipt:
            put(temp, plistlib.dumps(record, fmt=plistlib.FMT_BINARY))
        if os.path.lexists(self.app):
            os.rename(self.app, saved)
        inserted = False
        try:
            os.rename(staged, self.app)
            if write_receipt:
                if self.receipt.exists():
                    os.rename(self.receipt, old)
                os.rename(temp, self.receipt)
                inserted = True
            self.verify()
        except BaseException:
            if self.app.exists():
                os.rename(self.app, staged)
            if saved.exists():
                os.rename(saved, self.app)
            if inserted:
                self.receipt.unlink()
            if old.exists():
                os.rename(old, self.receipt)
            raise
        finally:
            if write_receipt:
                temp.unlink(missing_ok=True)
        if write_receipt:
            old.unlink(missing_ok=True)
