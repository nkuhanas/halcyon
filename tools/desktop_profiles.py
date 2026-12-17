"""Private profile publication. No parsing executable config and no app restarts."""
from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from personal_release import Failure, checked, digest, private_dir, put, require


def unique(pairs):
    result = {}
    for name, value in pairs:
        require(name not in result, "Duplicate profile property")
        result[name] = value
    return result


def document(data):
    try:
        profile = json.loads(data.decode("utf-8"), object_pairs_hook=unique)
        # Swift accepts some integer-valued JSON reals, and Foundation
        # equality can equate numbers and booleans. Keep the wire types exact.
        require(type(profile) is dict and type(profile["version"]) is int
                and type(profile["focusFollowsPointer"]) is bool
                and type(profile.get("cursorFollowsWorkspace", False)) is bool
                and type(profile["banks"]) is list
                and all(type(bank) is list and all(type(n) is int for n in bank) for bank in profile["banks"])
                and type(profile["applicationHomes"]) is dict
                and all(type(n) is int for n in profile["applicationHomes"].values()),
                "Profile fields have incorrect types")
        if "pointers" in profile:
            require(type(profile["pointers"]) is list, "Invalid pointer rules")
            for rule in profile["pointers"]:
                device, tuning = rule["device"], rule["tuning"]
                require(type(device["vendor"]) is int and type(device["product"]) is int
                        and type(tuning["acceleration"]) is int and type(tuning["reverseVertical"]) is bool
                        and ("speed" not in tuning or type(tuning["speed"]) is int), "Invalid pointer setting")
        return profile
    except (ValueError, KeyError, TypeError, RecursionError) as error:
        raise Failure("Invalid profile document") from error


def read_file(path, limit, *, mode=None):
    require(path.absolute() == path.resolve(), "Profile links are not supported")
    file = checked(path, limit=limit)
    if mode is not None:
        require(file.stat().st_mode & 0o7777 == mode, "Unsafe installed profile permissions")
    return file.read_bytes()


def revision(root):
    base = root / "Profiles"
    active = base / "active"
    if not os.path.lexists(active):
        return None
    checked(base, directory=True)
    token = read_file(active, 64, mode=0o600)
    require(re.fullmatch(b"[0-9a-f]{64}", token), "Invalid profile pointer")
    return token.decode("ascii")


@dataclass(frozen=True, repr=False)
class Candidate:
    data: bytes
    banks: list
    shortcuts: int
    hooks: dict

    @property
    def revision(self):
        return digest(self.data)

    def summary(self):
        return (f"{self.revision[:12]} · {sum(map(len, self.banks))} slots · "
                f"{self.shortcuts} shortcuts · {len(self.hooks)} pinned helpers")


def validate(validator, file, *, installed=False):
    data = read_file(file, 32768, mode=0o600 if installed else None)
    parsed = document(data)
    try:
        result = subprocess.run([validator], input=data, capture_output=True, timeout=8)
    except subprocess.TimeoutExpired as error:
        raise Failure("Profile validation timed out") from error
    if result.returncode:
        reason = result.stderr.decode("utf-8", "replace").strip()
        raise Failure(reason if re.fullmatch("Invalid profile · [a-z]+", reason) else "Invalid profile")
    summary = json.loads(result.stdout)
    folder = file.parent if installed else file.parent / "hooks"
    hooks = {}
    for name, pin in summary["hooks"].items():
        # Names and pins come from the checked tool, never the profile.
        require(re.fullmatch("[a-z-]+[.]sh", name), "Unexpected helper role")
        data_for_hook = read_file(folder / name, 65536, mode=0o700 if installed else None)
        require(digest(data_for_hook) == pin, "Unqualified helper: " + name)
        hooks[name] = data_for_hook
    return Candidate(data, parsed["banks"], summary["shortcuts"], hooks)


def current(validator, root):
    token = revision(root)
    require(token, "Install a profile with tools/apps.sh profile install")
    folder = root / "Profiles" / token
    candidate = validate(validator, folder / "profile.json", installed=True)
    require(candidate.revision == token, "Installed profile has changed")
    return candidate


def install(validator, root, candidate, *, managed):
    """Caller owns the maintenance locks. Stage fully before replacing one pointer."""
    private_dir(root)
    base = root / "Profiles"
    private_dir(base)
    prior = revision(root)
    if managed:
        # Old releases had exactly these two banks. A changed bank map
        # needs a deliberate migration of the current login's parked homes.
        banks = current(validator, root).banks if prior else [list(range(1, 11)), list(range(11, 21))]
        require(banks == candidate.banks, "Cannot change banks while WM homes are enrolled")
    folder = base / candidate.revision
    if not os.path.lexists(folder):
        with tempfile.TemporaryDirectory(dir=base, prefix=".stage-") as name:
            stage = Path(name)
            put(stage / "profile.json", candidate.data)
            for hook, payload in candidate.hooks.items():
                put(stage / hook, payload, 0o700)
            require(candidate == validate(validator, stage / "profile.json", installed=True),
                    "Staged profile differs")
            os.rename(stage, folder)
    private_dir(folder)
    require(candidate == validate(validator, folder / "profile.json", installed=True),
            "Conflicting installed profile")
    if prior != candidate.revision:
        put(base / "active", candidate.revision.encode("ascii"))
    require(current(validator, root) == candidate, "Profile selection failed")
