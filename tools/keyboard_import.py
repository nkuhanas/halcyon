"""One-way, offline import. No rule engine, command execution or live installation."""
import json
from pathlib import Path
import re
import sys


LAYERS = {
    "caps_super_layer": "superKey", "control_layer": "control", "physical_alt_layer": "alt",
    "moonlight_session_active": "stream", "moonlight_remote_input": "remote",
    "yazi_file_selection_active": "files",
}
KEYS = {
    "grave_accent_and_tilde": "grave", "hyphen": "minus", "equal_sign": "equal",
    "open_bracket": "leftBracket", "close_bracket": "rightBracket", "non_us_backslash": "iso",
    "return_or_enter": "return", "delete_or_backspace": "backspace", "delete_forward": "delete",
    "spacebar": "space", "page_up": "pageUp", "page_down": "pageDown", "caps_lock": "caps",
    "print_screen": "print", "keypad_period": "padDot", "keypad_hyphen": "padMinus",
    "keypad_slash": "padSlash", "keypad_equal_sign": "padEqual",
    "keypad_plus": "padPlus", "keypad_multiply": "padMultiply", "keypad_enter": "padEnter",
    **{f"keypad_{x}": f"pad{x}" for x in range(10)},
    **{x + "_arrow": x for x in ["left", "down", "up", "right"]},
    **{side + "_" + name: side + name.title() for side in ("left", "right")
       for name in ("control", "shift", "option", "command")},
}


def expect(ok):
    if not ok:
        raise ValueError("Unsupported mapping")


def fields(value, *allowed):
    expect(type(value) is dict and set(value).issubset(allowed))


def name(value):
    return KEYS.get(value, value)


def selector(condition):
    if "file_paths" in condition:
        expect(condition["file_paths"] == ["^/Users/[^/]+/Library/Application Support/minecraft/runtime/.*/bin/java$"])
        return ["~/Library/Application Support/minecraft/runtime/*/bin/java"]
    result = []
    for pattern in condition["bundle_identifiers"]:
        expect(pattern.startswith("^"))
        text = pattern[1:].replace(r"\.", ".")
        if text.endswith(".*$"):
            text = text[:-3] + "*"
        elif text.endswith("$"):
            text = text[:-1]
        else:
            text += "*"
        expect(re.fullmatch(r"[\w.-]+\*?", text))
        result.append(text)
    return result


def utility(command):
    # An exact, finite grammar. Paths in the legacy document never become
    # installed paths or arguments. The result is a capability identifier.
    capture = re.fullmatch(r'/usr/bin/open -g -n "\$HOME/Applications/Halcyon Capture\.app" --args '
                           r'(still|full|gif|video|stop)', command)
    if capture:
        return "capture." + capture[1]
    if command == "/usr/bin/open -a OBS":
        return "launchOBS"
    nudge = re.fullmatch(r'/usr/bin/osascript "\$HOME/Code/dotfiles/arch-hyprland-dotfiles/macos/scripts/'
                         r'move-window\.applescript" (left|right|up|down)', command)
    if nudge:
        return "wm.nudge." + nudge[1]
    old = re.fullmatch(r"(/bin/bash|/usr/bin/osascript) /Users/[\w.-]+/Code/dotfiles/"
                       r"arch-hyprland-dotfiles/macos/(scripts|yazi)/([a-z.-]+)( [\w]+)?", command)
    expect(old is not None)
    if old[1] == "/usr/bin/osascript":
        expect(old.groups()[1:] == ("yazi", "paste-file-picker.applescript", None))
        return "pasteFiles"
    expect(old[2] == "scripts")
    verb = old[3] + (old[4] or "")
    if re.fullmatch(r"focus-workspace\.sh ([1-9]|1[0-9]|20)", verb):
        return "wm.workspace." + verb.split(" ")[1]
    return {
        "moonlight-focus-state.sh remote": "stream.remote",
        "moonlight-focus-state.sh local": "stream.local",
        "sleep-mode.sh toggle": "toggleSleep",
        "restart-mac.sh": "confirmRestart",
        "capture-pwa-launch-workspace.sh": None,  # retired, keep Spotlight
    }[verb]


def translate(item, applications, bindings):
    fields(item, "type", "description", "from", "to", "conditions", "to_after_key_up")
    expect(item["type"] == "basic")
    source = item["from"]
    fields(source, "key_code", "pointing_button", "any", "modifiers")
    expect(len(set(source) - {"modifiers"}) == 1)
    if "any" in source:
        key = {"key_code": "*", "consumer_key_code": "media"}[source["any"]]
    else:
        key = name(source.get("key_code") or source["pointing_button"])
    rule = dict(keys=[key])
    modifiers = source.get("modifiers", {})
    fields(modifiers, "mandatory", "optional")
    for old, new in [("mandatory", "require"), ("optional", "allow")]:
        if old in modifiers:
            rule[new] = list(map(name, modifiers[old]))
    for condition in item.get("conditions", []):
        kind = condition["type"]
        if kind in ("variable_if", "variable_unless"):
            fields(condition, "type", "name", "value")
            expect(condition["value"] == 1)
            rule.setdefault("active" if kind == "variable_if" else "inactive", []).append(LAYERS[condition["name"]])
        else:
            expect(kind in ("frontmost_application_if", "frontmost_application_unless"))
            fields(condition, "type", "file_paths", "bundle_identifiers")
            expect(len(condition) == 2)
            group = selector(condition)
            label = next((k for k, v in applications.items() if v == group), "context" + str(len(applications) + 1))
            applications[label] = group
            field = "only" if kind.endswith("_if") else "outside"
            expect(field not in rule)
            rule[field] = [label]
    effects = item["to"]
    after = item.get("to_after_key_up")
    if effects == [{"key_code": "caps_lock", "hold_down_milliseconds": 200}, {"key_code": "vk_none"}]:
        expect(not after)
        return dict(rule, emit="toggleCaps")
    output = []
    switch = None
    for effect in effects:
        if "set_variable" in effect:
            fields(effect, "set_variable")
            var = effect["set_variable"]
            fields(var, "name", "value")
            layer = LAYERS[var["name"]]
            if layer == "files":
                expect(var["value"] == 0)
                rule["disarm"] = True
            elif layer == "remote":
                expect(var["value"] in (1, 0))
                switch = "stream.remote" if var["value"] else "stream.local"
            else:
                expect(layer in ("control", "superKey", "alt") and var["value"] == 1)
                expect(after == [{"set_variable": {"name": var["name"], "value": 0}}])
                after = None
                output.append("hold." + layer)
        elif "shell_command" in effect:
            fields(effect, "shell_command", "repeat")
            expect(effect.get("repeat", False) is False)
            action = utility(effect["shell_command"])
            if action is not None:
                output.append(action)
        elif effect == {"from_event": True}:
            output.append("pass")
        else:
            fields(effect, "key_code", "pointing_button", "modifiers")
            target = name(effect.get("key_code") or effect["pointing_button"])
            flags = effect.get("modifiers", [])
            if re.fullmatch("f(1[3-9]|20)", target):
                order = {"left_control": "ctrl", "left_option": "alt", "left_command": "cmd", "left_shift": "shift"}
                transport = "-".join([order[k] for k in flags] + [target])
                output.append("wm." + bindings[transport])
            else:
                output.append("pass" if key == target else "key." + target)
                if flags:
                    rule["add"] = list(map(name, flags))
    expect(not after and len(output) <= 1 and (not switch or output == [switch]))
    expect(not effects or output)
    return dict(rule, emit=output[0] if output else "block")


def convert(configuration, profile):
    selected, = [v for v in configuration["profiles"] if v.get("selected")]
    fields(selected, "name", "selected", "devices", "virtual_hid_keyboard", "complex_modifications")
    fields(selected["complex_modifications"], "rules")
    devices, applications, rules = [], {}, []
    for device in selected.get("devices", []):
        fields(device, "identifiers", "simple_modifications")
        ids = device["identifiers"]
        fields(ids, "is_keyboard", "vendor_id", "product_id")
        expect(ids["is_keyboard"] is True)
        changes = {}
        for entry in device["simple_modifications"]:
            fields(entry, "from", "to")
            fields(entry["from"], "key_code")
            target, = entry["to"]
            fields(target, "key_code")
            code = name(entry["from"]["key_code"])
            expect(code not in changes)
            changes[code] = name(target["key_code"])
        devices.append(dict(id=dict(vendor=ids["vendor_id"], product=ids["product_id"]), normalize=changes))
    for block in selected["complex_modifications"]["rules"]:
        fields(block, "description", "manipulators")
        for item in block["manipulators"]:
            rule = translate(item, applications, profile["bindings"])
            key, = rule["keys"]
            if (rules and key not in rules[-1]["keys"] and len(rules[-1]["keys"]) < 128
                    and dict(rules[-1], keys=[key]) == rule and rule["emit"] in ("block", "pass")):
                rules[-1]["keys"].append(key)
            else:
                rules.append(rule)
    return dict(version=1, devices=devices, applications=applications, rules=rules)


def unique(pairs):
    result = dict(pairs)
    expect(len(result) == len(pairs))
    return result


def read(path):
    expect(path.is_file() and path.stat().st_size <= 2_097_152)
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: python3 -IB tools/keyboard_import.py SOURCE.json PROFILE.json > PRIVATE.json")
    try:
        keyboard = convert(read(Path(sys.argv[1])), read(Path(sys.argv[2])))
    except (ValueError, KeyError, TypeError, IndexError, OSError, RecursionError):
        sys.exit("Unsupported keyboard profile. No keyboard settings changed.")
    print(json.dumps(keyboard, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
