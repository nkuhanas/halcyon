"""Compare disposable publisher processes, excluding keyboard arming and resident IPC."""
import hashlib
import json
from pathlib import Path
import subprocess as sub
import sys
import tempfile
import time


def require(ok):
    if not ok:
        sys.exit("Fixture or result mismatch")


# Accept only the exact former companion source. Rewrite it in memory,
# remove all command invocation and use an isolated board for every turn.
def fixture(raw):
    require(hashlib.sha256(raw).hexdigest() == "e2ea6c64dba5039bc0e2d91e889f26d06a7e6825ffe164d6e9c37a29ca9cc651")
    body = raw.decode().split("    -- Arm the expensive", 1)[0]
    body = "\n".join(line for line in body.splitlines()
                     if not line.startswith("property armFilePickerCommand"))
    body = body.replace("generalPasteboard()", "pasteboardWithUniqueName()")
    require(body.count("pasteboardWithUniqueName()") == 1 and "generalPasteboard" not in body
            and "do shell" not in body and "--arm-files" not in body)
    return body + """
    set itemCount to (pasteboard's pasteboardItems()'s |count|()) as integer
    pasteboard's releaseGlobally()
    return itemCount
end run
"""


def measure(command, data):
    before = time.perf_counter_ns()
    result = sub.run(command, input=data, capture_output=True, timeout=5)
    elapsed = time.perf_counter_ns() - before
    require(result.returncode == 0 and result.stdout.strip() == b"8")
    return elapsed


def compare(source):
    binary = Path(__file__).resolve().parents[2] / ".build/release/halcyon-services-check"
    with tempfile.TemporaryDirectory() as scratch:
        path = Path(scratch)
        script = path / "prior.applescript"
        script.write_text(fixture(source))
        files = [path / f"example {i} · λ.txt" for i in range(8)]
        for file in files:
            file.touch()
        jobs = {"legacy": (["/usr/bin/osascript", script, *files], b""),
                "native": ([binary, "--private-files"], b"".join(bytes(f) + b"\0" for f in files))}
        for i in range(44):
            row = {}
            for name in list(jobs) if i % 2 == 0 else reversed(jobs):
                row[name] = measure(*jobs[name])
            if i >= 4:
                print(json.dumps(row, sort_keys=True))


if __name__ == "__main__":
    if sys.argv[1:] != ["--private-boards"]:
        sys.exit(64)
    compare(sys.stdin.buffer.read(16384))
