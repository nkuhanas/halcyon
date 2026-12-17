"""Independent synthetic source. No installed configurations or services."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from keyboard_compare import examples
from keyboard_import import convert, utility


class Migration(unittest.TestCase):
    def test_no_shell(self):
        for text in ["/bin/bash arbitrary", "/usr/bin/open -a OBS; exit", "cd /",
                     '/usr/bin/open -g -n "$HOME/Applications/Halcyon Capture.app" --args anything']:
            with self.assertRaises((KeyError, ValueError)):
                utility(text)

    def test_order(self):
        def send(key, target, *flags):
            return {"type": "basic", "from": {"key_code": key},
                    "to": [{"key_code": target, "modifiers": list(flags)}]}

        bindings = {"ctrl-alt-f19": "workspace.4"}
        rules = [send("a", "a", "left_option"), send("b", "b", "left_option"),
                 send("r", "f19", "left_control", "left_option"),
                 {"type": "basic", "from": {"any": "key_code"}, "to": []}]
        source = {"profiles": [{"selected": True, "complex_modifications": {"rules": [{"manipulators": rules}]}}]}
        keyboard = convert(source, dict(bindings=bindings))
        self.assertEqual(len(keyboard["rules"]), 3)
        self.assertEqual(keyboard["rules"][0]["keys"], ["a", "b"])
        self.assertEqual(keyboard["rules"][1]["emit"], "wm.workspace.4")
        self.assertEqual(keyboard["rules"][2]["emit"], "block")
        self.assertGreater(len(list(examples(rules, keyboard, bindings))), 10)
        rules[0]["to_if_alone"] = []
        with self.assertRaises(ValueError):
            convert(source, dict(bindings=bindings))


if __name__ == "__main__":
    unittest.main()
