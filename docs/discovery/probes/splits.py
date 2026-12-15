"""Pinned insertion script. Only fake clients and synthetic focus files. Inspect effects."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

from glue import prepare


def run_case(root, name, frame, pointer, expected, *, history=None, anchor=None,
             skip_focus=False, fail_join=False):
    # Hold the fake geometry fixed so that swaps are visible as requested actions.
    width, height = frame
    x, y = pointer
    rows = [f"mouse\t{x}\t{y}"]
    if history is not None:
        rows.append("window\t10\t-600\t0\t600\t960")
    if width >= height:
        rows.extend([f"window\t20\t0\t0\t{width // 2}\t{height}",
                     f"window\t30\t{width // 2}\t0\t{width // 2}\t{height}"])
    else:
        rows.extend([f"window\t20\t0\t0\t{width}\t{height // 2}",
                     f"window\t30\t0\t{height // 2}\t{width}\t{height // 2}"])
    (root / "geometry").write_text("\n".join(rows) + "\n")
    (root / "calls").write_text("")
    focus = root / f"aerospace-pointer-tiling-{os.getuid()}" / "focus.tsv"
    focus.parent.mkdir(exist_ok=True)
    focus.unlink(missing_ok=True)
    if history == "before":
        focus.write_text("20\t10\t0\t0\t600\t960\t-600\t0\t600\t960\n")
    elif history == "after":
        focus.write_text("30\t20\t600\t0\t600\t960\t0\t0\t600\t960\n")
    env = dict(HOME=str(root), TMPDIR=str(root), PATH="/usr/bin:/bin:/usr/sbin:/sbin",
               AEROSPACE_WINDOW_ID="30", AEROSPACE_INSERT_FOCUS_NEW=str(not skip_focus).lower(),
               COUNT="2" if history is None else "3", FAIL_JOIN=str(int(fail_join)))
    if anchor is not None:
        env["AEROSPACE_INSERT_ANCHOR_ID"] = str(anchor)
    result = subprocess.run(["/bin/bash", "dwindle-insert.sh"], env=env, cwd=root,
                            timeout=5, capture_output=True)
    calls = (root / "calls").read_text().splitlines()
    if result.returncode != (7 if fail_join else 0):
        raise ValueError((name, result.returncode))
    swaps = [c.split()[-1] for c in calls if c.startswith("swap ")]
    layouts = [c.split()[-1] for c in calls if c.startswith("layout ")]
    focuses = calls.count("focus --window-id 30")
    if focuses != int(not skip_focus):
        raise ValueError((name, "Unexpected focus", calls))
    if fail_join:
        if layouts or "join-with --window-id 30 left" not in calls:
            raise ValueError((name, "Expected failed join"))
    else:
        layout = "h_tiles" if expected in ("left", "right") else "v_tiles"
        swap = [] if expected == ("right" if width >= height else "down") else [expected]
        if layouts != [layout] or swaps != swap:
            raise ValueError((name, calls))
    return {"name": name, "frame": frame, "pointer": pointer, "history": history,
            "explicitAnchor": anchor, "layouts": layouts, "swaps": swaps,
            "focusRequests": focuses, "status": result.returncode}


def run(root):
    prepare(root)
    geometry = root / ".local/bin/aerospace-window-geometry"
    geometry.write_text('#!/bin/bash\ncat "$HOME/geometry"\n')
    client = root / "aerospace-client.sh"
    client.write_text(r'''#!/bin/bash
echo "$*" >> "$HOME/calls"
case "$1" in
  list-windows)
    case "$2" in
      --all) printf '30\t3\th_tiles\tProbe\torg.example.probe\n' ;;
      --focused) echo 20 ;;
      --workspace)
        if [[ "$COUNT" == 3 ]]; then printf '10\th_tiles\n'; fi
        printf '20\th_tiles\n30\th_tiles\n' ;;
    esac ;;
  join-with) if [[ "$FAIL_JOIN" == 1 ]]; then exit 7; fi ;;
esac
''')
    results = []
    for name, frame, pointer, expected in [
        ("wide-left", (1200, 600), (599, 200), "left"),
        ("wide-midpoint", (1200, 600), (600, 200), "right"),
        ("square-left", (800, 800), (399, 100), "left"),
        ("square-midpoint", (800, 800), (400, 100), "right"),
        ("tall-above", (600, 960), (400, 479), "up"),
        ("tall-midpoint", (600, 960), (400, 480), "down"),
    ]:
        results.append(run_case(root, name, frame, pointer, expected))
    for name, expected, options in [
        ("prior-focus", "up", dict(history="before")),
        ("new-focus", "up", dict(history="after")),
        ("explicit-anchor", "left", dict(history="after", anchor=20)),
        ("stale-anchor", "up", dict(history="after", anchor=999)),
        ("failed-join", None, dict(history="before", fail_join=True)),
        ("failed-join-without-focus", None, dict(history="before", fail_join=True, skip_focus=True)),
    ]:
        results.append(run_case(root, name, (1200, 960), (450, 200), expected, **options))
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as scratch:
        run(Path(scratch))
