"""Shared primitives for local, per-user Halcyon releases. No work at import."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
import time

CTL = "/bin/launchctl"
# Retain the existing certificate and its designated requirements across
# the suite migration. A display name is only a lookup hint.
LOCAL = "Halcyon WM Local Development"
WM = "io.halcyon.wm"
BAR = "io.halcyon.bar"
CAPTURE = "io.halcyon.capture"
INPUT = "io.halcyon.input"
SETTINGS = "io.halcyon.settings"
FILES = "io.halcyon.files"
MEDIA = "io.halcyon.media"
PRODUCTS = {"wm": WM, "bar": BAR, "capture": CAPTURE, "input": INPUT, "settings": SETTINGS, "files": FILES,
            "media": MEDIA}


class Failure(Exception):
    pass


def require(value, message):
    if not value:
        raise Failure(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def checked(path, *, directory=False, limit=1024 * 1024):
    st = path.lstat()
    valid = (stat.S_ISDIR(st.st_mode) if directory else
             stat.S_ISREG(st.st_mode) and st.st_nlink == 1 and 0 < st.st_size <= limit)
    require(valid and st.st_uid == os.getuid() and not st.st_mode & 0o022, "Unsafe file: " + path.name)
    return path


def private_dir(path):
    path.mkdir(mode=0o700, exist_ok=True)
    checked(path, directory=True)
    require(not path.stat().st_mode & 0o077, "Expected private storage: " + path.name)


def put(path, data, mode=0o600):
    if os.path.lexists(path):
        checked(path)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".bar-")
    try:
        with os.fdopen(fd, "wb") as out:
            os.fchmod(fd, mode)
            out.write(data)
            out.flush()
            os.fsync(fd)
        os.replace(tmp, path)
    finally:
        Path(tmp).unlink(missing_ok=True)


def run(*args, codes=(0,), timeout=6, data=None):
    stdin = {"stdin": subprocess.DEVNULL} if data is None else {"input": data}
    try:
        result = subprocess.run(args, **stdin, capture_output=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as err:
        raise Failure("Could not finish " + Path(args[0]).name) from err
    require(result.returncode in codes, f"{Path(args[0]).name} {args[1]} failed ({result.returncode})")
    return result


def wait_for(condition, seconds, message):
    deadline = time.monotonic() + seconds
    while True:
        if condition():
            return
        if time.monotonic() >= deadline:
            raise Failure(message)
        time.sleep(0.25)


class MacHost:
    identifier = None

    def __init__(self):
        self.domain = f"gui/{os.getuid()}"

    def loaded(self, label):
        return run(CTL, "print", f"{self.domain}/{label}", codes=(0, 113)).returncode == 0

    def running(self, name):
        return run("/usr/bin/pgrep", "-x", "-U", str(os.getuid()), name, codes=(0, 1)).returncode == 0

    def unload(self, label):
        run(CTL, "bootout", f"{self.domain}/{label}", timeout=20)
        wait_for(lambda: not self.loaded(label), 8, "Login item did not unload")

    def load(self, path):
        run(CTL, "bootstrap", self.domain, str(path), timeout=20)

    def report(self, binary):
        return json.loads(run(str(binary), "status", "--json").stdout)

    def start(self, label):
        # Never -k. A manual repair must not kill a healthy peer.
        run(CTL, "kickstart", f"{self.domain}/{label}", timeout=12)

    def verify(self, binary):
        run("/usr/bin/codesign", "--verify", "--strict", str(binary))

    @property
    def login_keychain(self):
        return str(Path.home() / "Library/Keychains/login.keychain-db")

    def certificate(self):
        # Look up only the public certificate on explicit opt-in or upgrade.
        # A name can identify a candidate, never a replacement signer.
        data = run("/usr/bin/security", "find-certificate", "-a", "-p", "-c", LOCAL,
                   self.login_keychain).stdout
        match = re.fullmatch(rb"\s*-----BEGIN CERTIFICATE-----\s+([A-Za-z0-9+/=\r\n]+)"
                             rb"-----END CERTIFICATE-----\s*", data)
        require(match, "Expected one local Halcyon WM code-signing certificate")
        return base64.b64decode(b"".join(match[1].split()), validate=True)

    def sign(self, path, certificate):
        require(self.identifier in PRODUCTS.values(), "Unknown signing target")
        # codesign uses the SHA-1 fingerprint as a Keychain selector. The
        # installer pins the full certificate by SHA-256 before and after.
        signer = ["--keychain", self.login_keychain, "--sign", hashlib.sha1(certificate).hexdigest()] \
            if certificate else ["--sign", "-"]
        try:
            run("/usr/bin/codesign", "--force", *signer, "--timestamp=none",
                "--identifier", self.identifier, str(path), timeout=300 if certificate else 15)
        except Failure as error:
            raise Failure("Signing did not complete. The installed app is unchanged. "
                          "Check the local signing key and login Keychain.") from error

    def check_signer(self, path, pin):
        with tempfile.TemporaryDirectory() as folder:
            prefix = str(Path(folder) / "cert")
            run("/usr/bin/codesign", "-d", "--extract-certificates=" + prefix, str(path))
            certificate = checked(Path(prefix + "0")).read_bytes()
        require(digest(certificate) == pin, "Unexpected installed certificate")
        fingerprint = hashlib.sha1(certificate).hexdigest()
        expected = f'identifier "{self.identifier}" and certificate leaf = H"{fingerprint}"'
        run("/usr/bin/codesign", "--verify", "--strict", "-R=" + expected, str(path))
        actual = run("/usr/bin/codesign", "-d", "-r-", str(path)).stdout.decode().strip()
        require(actual == "designated => " + expected, "Unexpected application code requirement")


def shared_pin(root):
    """Read the public certificate pin. Status and verification never use a private key."""
    policy = root / "local-signing.json"
    if not os.path.lexists(policy):
        return None
    checked(root, directory=True)
    pin = json.loads(checked(policy).read_bytes())
    require(isinstance(pin, dict) and set(pin) == {"version", "sha256"} and pin["version"] == 1
            and isinstance(pin["sha256"], str) and re.fullmatch("[0-9a-f]{64}", pin["sha256"]),
            "Invalid local signing pin")
    return pin["sha256"]


def enroll_signer(root, host, installed):
    """Explicitly extend an already verified local WM identity. Never rotate it here."""
    private_dir(root)
    public = host.certificate()
    require(public and digest(public) == installed, "The WM and local certificate do not match")
    prior = shared_pin(root)
    require(prior is None or prior == installed, "The suite already pins another certificate")
    if prior is None:
        put(root / "local-signing.json", json.dumps({"version": 1, "sha256": installed}).encode())
    require(shared_pin(root) == installed, "Could not verify the local signing pin")


def signing_certificate(host, pin):
    public = host.certificate()
    require(public and digest(public) == pin, "Local signing certificate changed. Installed release unchanged.")
    return public
