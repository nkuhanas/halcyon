"""Keyboard maintenance for the signed Input login app. No vendor lifecycle."""
import json
import re
import subprocess

from desktop_profiles import read_file, unique
from personal_release import INPUT, digest, require, run, wait_for


def command(app, mode, directory):
    with app.exclusive():
        app.verify()
        executable = str(app.app / app.binary)

        def status():
            result = run(executable, "--keyboard-status", codes=(0, 3))
            return json.loads(result.stdout) if result.returncode == 0 else {}

        def inspect():
            return json.loads(run(executable, "--keyboard-inspect").stdout)

        if mode == "status":
            view = inspect()
            report = status()
            print(f"Keyboard · {report.get('mode', 'offline')} · WM "
                  + ("connected" if report.get("connected") else "disconnected"))
            print(f"Hardware · {view['eligible']} eligible · {view['external']} external · "
                  f"{view['occupied']} with mappings")
            if view.get("foreign"):
                print(f"Another app changed the key map on {view['foreign']} keyboard(s). Halcyon leaves it alone "
                      "and stays off. Turn off that app's key remapping, then restart the Mac.")
            if report:
                print(f"Requests · {report['admitted']} admitted · {report['refused']} refused · "
                      f"{report['uncertain']} uncertain · {report.get('pending', 0)} pending · "
                      f"{report['utilityFailures']} utility failures")
                if report.get("laptopScreen"):
                    print(f"Laptop screen · {report['laptopScreen']}")
                if report.get("passwordEntry"):
                    print(f"Password field · active, so macOS hides keys · {report['passwordChords']} chords registered")
                if report.get("passwordUses"):
                    print(f"Chords used in password fields · {report['passwordUses']}")
                times = report.get("admission")
                if times:
                    points = " · ".join(f"{k[:-2]} {times[k]}" for k in ("p50US", "p95US", "p99US", "maxUS")
                                        if k in times)
                    print(f"WM admission round trip · latest {times['count']} admitted · µs · {points}")
            return
        if mode == "bypass":
            run(executable, "--keyboard-bypass")
            wait_for(lambda: status().get("mode") in (None, "bypass", "inactive", "suspended"), 5,
                     "Bypass requested. Check keyboard status.")
            print("Keyboard mappings disabled. The pointer service remains independent.")
            return
        require(mode in ("check", "install", "apply", "enable"), "Unknown keyboard operation")
        source = read_file(directory / "keyboard.json", 262144)
        keyboard = json.loads(source, object_pairs_hook=unique)

        def submit(name):
            try:
                result = subprocess.run([executable, "--keyboard-" + name], input=source,
                                        timeout=6, capture_output=True)
            except subprocess.TimeoutExpired:
                require(False, "Keyboard validation timed out")
            require(result.returncode == 0, "Keyboard profile or active desktop mismatch")
            return json.loads(result.stdout)

        summary = submit("check")
        size = sum(len(r["keys"]) for r in keyboard["rules"])
        require(summary == {"positions": size}, "Unexpected keyboard revision. Update Input first.")
        print(f"Keyboard · {size} positions · {len(keyboard['rules'])} ordered groups · native utilities")
        if mode == "check":
            return
        if mode in ("install", "apply"):
            if mode == "install":
                require(inspect()["enabled"] == 0, "Use keyboard apply to replace an enabled map")
            require(submit("install") == summary, "Keyboard summary changed")
            if mode == "apply" and inspect()["enabled"]:
                def applied():
                    state = status()
                    return state.get("mode") == "ready" and state["revision"].startswith(digest(source))
                wait_for(applied, 6, "The current keyboard has not acknowledged the new map")
            return
        require(app.registered() and app.host.loaded(INPUT) and app.ready(), "Start the existing Input login app first")
        device = inspect()
        require(device["eligible"] > 0 and (not device["occupied"] or device["enabled"]), "Check physical service mappings")
        access = app.assess()
        require(access.get("keyboard") and access["access"] and access["sender"], "Input preflight unavailable")
        # Require the exact staged map, even when it has never been activated.
        root = app.root.parent
        active = read_file(root / "Profiles/active", 64, mode=0o600).decode()
        require(re.fullmatch("[0-9a-f]{64}", active), "Bad selected profile")
        profile = json.loads(read_file(root / "Profiles" / active / "profile.json", 32768, mode=0o600))
        require(re.fullmatch("[a-z][a-z0-9-]{0,47}", profile["id"]), "Profile ID")
        staged = read_file(app.root / ("keyboard-" + profile["id"] + ".json"), 262144, mode=0o600)
        require(staged == source, "Install the checked keyboard map first")
        run(executable, "--keyboard-enable")

        def ready():
            view = status()
            return (view.get("mode") == "ready" and view["connected"] and view["profile"] == active
                    and view["revision"].startswith(digest(source)))
        wait_for(ready, 8, "Keyboard not confirmed. Inspect keyboard status. Use keyboard bypass for ordinary keys.")
        print("Halcyon Keyboard · direct WM link ready · both Shifts + Escape for ordinary keys")
