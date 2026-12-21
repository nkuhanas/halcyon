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

    @property
    def revision(self):
        return digest(self.data)

    def summary(self):
        return f"{self.revision[:12]} · {sum(map(len, self.banks))} slots"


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
    return Candidate(data, parsed["banks"])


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
        # Old releases had exactly these two banks. The WM regroups parked
        # homes when every slot keeps its order. Any other change to the bank
        # map needs a deliberate migration of the current login's homes.
        # Read only the banks, so a format change can still replace the prior snapshot.
        if prior:
            data = read_file(base / prior / "profile.json", 32768, mode=0o600)
            require(digest(data) == prior, "Installed profile has changed")
            banks = document(data)["banks"]
        else:
            banks = [list(range(1, 11)), list(range(11, 21))]
        require(sum(banks, []) == sum(candidate.banks, []), "Cannot change banks while WM homes are enrolled")
    folder = base / candidate.revision
    if not os.path.lexists(folder):
        with tempfile.TemporaryDirectory(dir=base, prefix=".stage-") as name:
            stage = Path(name)
            put(stage / "profile.json", candidate.data)
            require(candidate == validate(validator, stage / "profile.json", installed=True),
                    "Staged profile differs")
            os.rename(stage, folder)
    private_dir(folder)
    require(candidate == validate(validator, folder / "profile.json", installed=True),
            "Conflicting installed profile")
    if prior != candidate.revision:
        put(base / "active", candidate.revision.encode("ascii"))
    require(current(validator, root) == candidate, "Profile selection failed")


def system(validator, source, root=None):
    """Stage data only. Swift binds the installation to the active profile
    and records a login suppression token. Never print host or application data."""
    data = read_file(source, 32768)
    try:
        plan = json.loads(data, object_pairs_hook=unique)
        require(type(plan) is dict and type(plan["version"]) is int
                and type(plan["apps"]) is list and all(type(item["hidden"]) is bool for item in plan["apps"])
                and ("network" not in plan or (type(plan["network"]["acceptRoutes"]) is bool
                                               and type(plan["network"]["allowLAN"]) is bool)),
                "System profile fields have incorrect types")
        result = subprocess.run([validator, "stage-system" if root else "system"], input=data,
                                capture_output=True, timeout=8)
        require(result.returncode == 0, "Invalid system plan or incompatible active desktop")
        if root:
            envelope = json.loads(result.stdout, object_pairs_hook=unique)
            require(envelope["plan"] == plan and re.fullmatch("[a-z][a-z0-9-]{0,47}", plan["profile"])
                    and re.fullmatch(r"[A-F0-9-]{36}-[0-9]{1,10}", envelope["skipLogin"]),
                    "Unexpected staged plan")
            private_dir(root)
            private_dir(root / "System")
            target = root / "System" / (plan["profile"] + ".json")
            put(target, result.stdout)
            require(read_file(target, 35000, mode=0o600) == result.stdout, "System installation incomplete")
        return len(plan["apps"]), "network" in plan
    except (ValueError, KeyError, TypeError, RecursionError, subprocess.TimeoutExpired) as error:
        raise Failure("Invalid system plan") from error
