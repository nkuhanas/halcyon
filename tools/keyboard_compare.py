"""Opt-in comparison against an explicitly supplied historical document.

The Swift matcher receives generated cases, never a stream of actual events.
This oracle evaluates legacy conditions directly, with no compiled indexes.
"""
import json
from pathlib import Path
import random
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from keyboard_import import LAYERS, expect, name, read


BITS = dict(left_shift=1, right_shift=2, left_control=4, right_control=8,
            left_option=16, right_option=32, left_command=64, right_command=128,
            fn=256, shift=3, control=12, option=48, command=192, any=511)


def position(source):
    if "any" in source:
        return "*" if source["any"] == "key_code" else "media"
    return name(source.get("key_code") or source["pointing_button"])


def source_output(item, transports):
    """Cross-check destination and effects separately from precedence."""
    output, add, clear = "block", [], False
    for effect in item["to"]:
        if "set_variable" in effect:
            field = effect["set_variable"]["name"]
            if field == "yazi_file_selection_active":
                clear = True
            elif field != "moonlight_remote_input":
                output = "hold." + LAYERS[field]
        elif "shell_command" in effect:
            command = effect["shell_command"]
            if "focus-workspace" in command:
                output = "wm.workspace." + command.split()[-1]
            elif "move-window" in command:
                output = "wm.nudge." + command.split()[-1]
            elif "moonlight-focus-state" in command:
                output = "stream." + command.split()[-1]
            elif "Halcyon Capture" in command:
                output = "capture." + command.split()[-1]
            elif "sleep-mode" in command:
                output = "toggleSleep"
            elif "restart-mac" in command:
                output = "confirmRestart"
            elif "paste-file-picker" in command:
                output = "pasteFiles"
            elif command.endswith(" OBS"):
                output = "launchOBS"
            else:
                expect("capture-pwa-launch" in command)
        elif effect.get("from_event"):
            output = "pass"
        elif effect.get("key_code") == "caps_lock":
            return "toggleCaps", [], False
        else:
            code = position(effect)
            add = list(map(name, effect.get("modifiers", [])))
            if code in {f"f{n}" for n in range(13, 21)}:
                names = {"leftControl": "ctrl", "leftCommand": "cmd", "leftOption": "alt", "leftShift": "shift"}
                chord = frozenset([code] + [names[k] for k in add])
                route, = [v for k, v in transports.items() if frozenset(k.split("-")) == chord]
                return "wm." + route, [], False
            output = "pass" if code == position(item["from"]) else "key." + code
    return output, add, clear


def matches(rule, flags, layers, bundle, path):
    modifiers = rule["from"].get("modifiers", {})
    allowed = 0
    for value in modifiers.get("mandatory", []):
        if not flags & BITS[value]:
            return False
        allowed |= BITS[value]
    for value in modifiers.get("optional", []):
        allowed |= BITS[value]
    if flags & ~allowed:
        return False
    for condition in rule.get("conditions", []):
        if condition["type"].startswith("variable"):
            satisfied = condition["name"] in layers
        elif "file_paths" in condition:
            satisfied = any(re.search(pattern, "/Users/test/" + path) for pattern in condition["file_paths"])
        else:
            satisfied = any(re.search(pattern, bundle) for pattern in condition["bundle_identifiers"])
        if satisfied != condition["type"].endswith("_if"):
            return False
    return True


def normalization(selected, keyboard):
    """Compare both modifier sides by hardware identity, before rule lookup."""
    # Keep these translations independent of the importer's position table.
    codes = {f"{side}_{key}": side + key.title() for side in ("left", "right")
             for key in ("control", "command", "option", "shift")}
    codes.update(fn="fn", f18="f18")
    devices = {}
    for board in selected.get("devices", []):
        ids = board["identifiers"]
        identity = ids["vendor_id"], ids["product_id"]
        expect(ids["is_keyboard"] is True and identity not in devices)
        changes = {}
        for entry in board["simple_modifications"]:
            target, = entry["to"]
            position = codes[entry["from"]["key_code"]]
            expect(position not in changes)
            changes[position] = codes[target["key_code"]]
        devices[identity] = changes
    expect(len(devices) == len(keyboard["devices"]))
    actual = {(b["id"]["vendor"], b["id"]["product"]): b["normalize"] for b in keyboard["devices"]}
    expect(devices == actual)

    # Same vendor and different model, same model and different vendor, and
    # no hardware evidence must not pick up a board-specific normalization.
    probes = {None, *devices}
    for vendor, product in devices:
        probes.update([(vendor, product % 65535 + 1), (vendor % 65535 + 1, product)])
    rows = []
    for pair in sorted(probes, key=lambda p: p or (0, 0)):
        device = None if pair is None else dict(zip(("vendor", "product"), pair))
        for key in [*codes.values(), "c", "caps", "print"]:
            rows.append(dict(device=device, key=key, expected=devices.get(pair, {}).get(key, key)))
    return rows


def examples(rules, keyboard, bindings):
    native = [(n, key, rule) for n, rule in enumerate(keyboard["rules"]) for key in rule["keys"]]
    expect(len(rules) == len(native))
    result = {}
    items = set()
    bundles = [("", ""), ("org.example.editor", ""), ("", "Library/Application Support/minecraft/runtime/a/bin/java")]
    for group in keyboard["applications"].values():
        for identifier in group:
            if "/" not in identifier:
                bundles.append((identifier.replace("*", "test"), ""))
    for rule, (index, key, binding) in zip(rules, native):
        expect(position(rule["from"]) == key)
        actual = binding["emit"], binding.get("add", []), binding.get("disarm", False)
        expect(actual == source_output(rule, bindings))
        result.setdefault(key, []).append((index, rule))
        layers = frozenset(c["name"] for c in rule.get("conditions", []) if c["type"] == "variable_if")
        flags = 0
        for mod in rule["from"].get("modifiers", {}).get("mandatory", []):
            flags |= BITS[mod] & -BITS[mod]
        on = "help" if key == "*" else key
        for bundle, path in bundles:
            if matches(rule, flags, layers, bundle, path):
                for extra in (0, 1, 2, 16, 256):
                    items.add((on, flags | extra, tuple(sorted(layers)), bundle, path))
                break
    rng = random.Random(0x48414C)
    positions = sorted(set(result) - {"*"} | {"help"})
    for _ in range(12000):
        bundle, path = rng.choice(bundles)
        layers = tuple(key for key in LAYERS if rng.randint(0, 2) == 0)
        items.add((rng.choice(positions), rng.choice([0, 1, 16, 17, 32, 128, 256, rng.randrange(512)]),
                   layers, bundle, path))
    for key, flags, layers, bundle, path in sorted(items):
        eligible = result.get(key, [])
        if key != "media" and not key.startswith("button"):
            eligible = sorted(eligible + result.get("*", []), key=lambda x: x[0])
        winner = next((i for i, rule in eligible if matches(rule, flags, layers, bundle, path)), None)
        yield dict(key=key, flags=flags, layers=[LAYERS[x] for x in layers], bundle=bundle, executable=path, ordinal=winner)


def main():
    if len(sys.argv) != 5:
        sys.exit("usage: python3 -IB tools/keyboard_compare.py SOURCE PROFILE KEYBOARD CHECKER")
    source, profile, keyboard = [read(Path(p)) for p in sys.argv[1:4]]
    selected, = [v for v in source["profiles"] if v.get("selected")]
    rules = [rule for block in selected["complex_modifications"]["rules"] for rule in block["manipulators"]]
    hardware = normalization(selected, keyboard)
    data = json.dumps(dict(keyboard=keyboard, routes=list(profile["bindings"].values()), hardware=hardware)) + "\n"
    rows = list(examples(rules, keyboard, profile["bindings"]))
    subprocess.run([sys.argv[4], "compare"], text=True, check=True, timeout=90,
                   input=data + "".join(json.dumps(case) + "\n" for case in rows))
    changes = sum(len(board["normalize"]) for board in keyboard["devices"])
    print(f"PASS · {len(rules)} ordered positions and declared effects, including all transports")
    print(f"PASS · {changes} device overrides · {len(hardware)} compiled position checks including other hardware")


if __name__ == "__main__":
    main()
