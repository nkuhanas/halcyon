"""Read only committed dotfiles at the exact reference revision. Emit Markdown."""
from collections import defaultdict
import json
from pathlib import Path
import re
import subprocess
import sys
import tomllib

COMMIT = '9abd2be28bbf3d4cd13c1584ccbf20607945782a'
ROOT = Path(sys.argv[1])


def git(*args):
    return subprocess.check_output(["git", "-C", ROOT, *args])


def read(path):
    return git("show", f"{COMMIT}:macos/{path}")


def check(condition, message):
    if not condition:
        raise ValueError(message)


def transport():
    profile, = json.loads(read("karabiner/karabiner.json"))["profiles"]
    rule, = profile["complex_modifications"]["rules"]
    manip = rule["manipulators"]
    emit = defaultdict(list)
    mod = {"control": "ctrl", "option": "alt", "command": "cmd", "shift": "shift"}
    for i, m in enumerate(manip, 1):
        if any(c.get("name") == "moonlight_session_active" for c in m.get("conditions", [])):
            continue
        for event in m.get("to", []):
            key = event.get("key_code", "")
            if not re.fullmatch(r"f(1[3-9]|20)", key) or not event.get("modifiers"):
                continue
            mods = {re.sub("^(left|right)_", "", v) for v in event["modifiers"]}
            check(mods <= mod.keys(), "Unexpected modifier")
            chord = "-".join([v for k, v in mod.items() if k in mods] + [key])
            emit[chord].append(f"{i} {m['description'].split(' -> ')[0]}")
    cfg = tomllib.loads(read("aerospace/aerospace.toml").decode())
    receive = cfg["mode"]["main"]["binding"]
    check(set(emit) == set(receive), "Transport mismatch")
    print(f"One ordered list, {len(manip)} manipulators, "
          f"{sum(map(len, emit.values()))} local emissions, {len(emit)} unique chords.")
    print("The emitter labels come from generated descriptions. The chord comes from actual "
          "output events. Positions are one-based. Conditions still govern eligibility.\n")
    print("| Chord | Physical bindings by position | Receiver (checkout prefix omitted) |")
    print("| --- | --- | --- |")
    for chord, command in receive.items():
        command = re.sub(r"exec-and-forget /bin/bash .*/scripts/", "", command)
        check("/Users/" not in command, "Personal path")
        print(f"| `{chord}` | {', '.join(emit[chord])} | `{command}` |")


def precedence():
    rule, = json.loads(read("karabiner/karabiner.json"))["profiles"][0]["complex_modifications"]["rules"]
    items = rule["manipulators"]
    print("\n## First-match risks\n")
    print("Exact same from object and all earlier conditions repeated in the later rule. "
          "This simple relation does not model wildcard keys, optional modifiers, "
          "variable transitions or event timing. A match can be intentional.\n")
    print("| Earlier position | Later position | Earlier binding | Later binding |")
    print("| ---: | ---: | --- | --- |")
    for index, later in enumerate(items):
        for prior, earlier in enumerate(items[:index]):
            if earlier["from"] != later["from"]:
                continue
            if all(c in later.get("conditions", ()) for c in earlier.get("conditions", ())):
                first, last = earlier["description"], later["description"]
                print(f"| {prior + 1} | {index + 1} | {first} | {last} |")


def surface():
    entries = git("ls-tree", "-r", "--name-only", COMMIT, "macos").decode().splitlines()
    files = [name.removeprefix("macos/") for name in entries]
    groups = defaultdict(list)
    for name in files:
        prefix, _, tail = name.partition("/")
        groups[prefix].append(tail)
    blobs = [read(name) for name in files if not name.startswith("tests/") and not name.endswith(".md")]
    print("\n## Coupling indicators\n")
    print("Literal byte matches in tracked macOS files excluding Markdown and tests. Includes "
          "generated copies and comments. Counts cannot measure runtime frequency.\n")
    print("| Literal | Files | Matches |")
    print("| --- | ---: | ---: |")
    for term in ("/Users/", "/opt/homebrew", "/Applications/", "/tmp", "shlock", "osascript",
                 "firefoxpwa", "aerospace-client.sh"):
        counts = [b.count(term.encode()) for b in blobs]
        print(f"| `{term}` | {sum(bool(n) for n in counts)} | {sum(counts)} |")
    print(f"\n## Reference surface · {len(files)} tracked entries\n")
    print("The tree includes one incidental Finder metadata file. Its contents have no policy role.\n")
    for prefix, tails in sorted(groups.items()):
        print((f"- `{prefix}` ({len(tails)}) " + ", ".join(f"`{tail}`" for tail in tails if tail)).rstrip())


if __name__ == "__main__":
    print("# Generated reference index\n")
    print(f"Dotfiles revision `{COMMIT}`, subtree `macos/`. "
          "Reproduce with [reference.py](../probes/reference.py).\n")
    transport()
    precedence()
    surface()
