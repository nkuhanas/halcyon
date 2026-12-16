"""Measure only disposable media and detached UI. Historical data is never overwritten."""
from pathlib import Path
import hashlib
import json
import math
import os
import re
import resource
import subprocess as sub
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "docs/performance/ui-capture"
UI = ROOT / ".build/release/halcyon-ui-check"
MEDIA = ROOT / ".build/release/halcyon-capture-check"
CONTROL = "b9747acbbafe4adae75fbe3cac4a8b6390226f7b"
SCALE = "fps=15,scale=800:-1:flags=lanczos"

if not __debug__:
    sys.exit("Assertions required")


def run(*args, timeout=120):
    return sub.run(args, stdin=sub.DEVNULL, stdout=sub.PIPE, stderr=sub.PIPE, timeout=timeout,
                   check=True, cwd=ROOT, text=True, env={**os.environ, "LC_ALL": "C"})


def digest(data):
    return hashlib.sha256(data).hexdigest()


def measured_child(*args):
    result = run("/usr/bin/time", "-l", *args)
    def metric(name):
        return int(re.search(r"(\d+)\s+" + name, result.stderr)[1])
    return metric("peak memory footprint"), metric("maximum resident set size")


def usage():
    u = resource.getrusage(resource.RUSAGE_CHILDREN)
    return round(1e9 * (u.ru_utime + u.ru_stime))


def comparison(temp):
    """One synthetic MP4 for both implementations. No live capture tool, production
    configuration, installer, network endpoint or general clipboard is involved."""
    movie = temp / "fixture.mp4"
    run(MEDIA, "benchmark", "make", movie, "225")
    trials = {"native": [], "former": []}
    check = {}
    for index in range(9):
        for mode in (["native", "former"] if index % 2 == 1 else ["former", "native"]):
            output = temp / f"{index}-{mode}.gif"
            palette = temp / f"{index}.png"
            cmd = ("ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-n", "-i", movie)
            start = time.monotonic_ns()
            prior = usage()
            if mode == "native":
                samples = [measured_child(MEDIA, "benchmark", "gif", movie, output)]
            else:
                samples = [measured_child(*cmd, "-vf", SCALE + ",palettegen", palette),
                           measured_child(*cmd, "-i", palette, "-filter_complex",
                                          SCALE + "[x];[x][1:v]paletteuse", output)]
            cpu = usage() - prior
            elapsed = time.monotonic_ns() - start
            size = output.stat().st_size
            if index:
                trials[mode].append([elapsed, cpu, *map(max, zip(*samples)), size])
            info = json.loads(run("ffprobe", "-v", "error", "-show_entries",
                                  "stream=width,height,duration,nb_frames", "-of", "json", output).stdout)
            track, = info["streams"]
            assert (track["width"], track["height"], int(track["nb_frames"])) == (800, 450, 225)
            assert abs(float(track["duration"]) - 15) < 0.02
            if index == 8:
                decoded = run("ffmpeg", "-nostdin", "-hide_banner", "-i", movie, "-i", output, "-filter_complex",
                              "[0:v]settb=AVTB,setpts=N/(15*TB),format=yuv444p[x];"
                              "[1:v]settb=AVTB,setpts=N/(15*TB),format=yuv444p[y];[x][y]ssim",
                              "-f", "null", "-")
                value = float(re.search(r"SSIM .* All:([0-9.]+)", decoded.stderr)[1])
                check[mode] = {"ssim": value, "frames": int(track["nb_frames"]), "seconds": float(track["duration"])}
    return {"gif": trials, "check": check, "source": digest(movie.read_bytes()),
            "former": CONTROL, "ffmpeg": run("ffmpeg", "-version").stdout.split()[2]}


def measure(kind):
    assert not run("git", "status", "--porcelain", "--", "Package.swift", "packages", "tests", "integrations").stdout
    product = UI if kind == "ui" else MEDIA
    run("tools/build.sh", "release", product.name, timeout=300)
    data = {"revision": run("git", "rev-parse", "HEAD").stdout.strip(), "kind": kind,
            "os": run("sw_vers", "-buildVersion").stdout.strip(),
            "toolchain": run("xcrun", "swiftc", "-version").stdout.splitlines()[0],
            "sdk": run("xcrun", "--sdk", "macosx", "--show-sdk-version").stdout.strip()}
    if kind == "ui":
        data["samples"] = json.loads(run(UI, "benchmark").stdout)
    else:
        with tempfile.TemporaryDirectory() as raw:
            temp = Path(raw)
            data["samples"] = {str(width): json.loads(run(MEDIA, "benchmark", "png", temp, str(width)).stdout)
                               for width in (1920, 3840)}
            data.update(comparison(temp))
    validate(data, kind)
    assert data["revision"] == run("git", "rev-parse", "HEAD").stdout.strip()
    print(json.dumps(data, sort_keys=True, separators=(",", ":")))


def validate(data, kind):
    assert data["kind"] == kind and re.fullmatch("[0-9a-f]{40}", data["revision"])
    assert "6.3.3" in data["toolchain"] and data["sdk"] == "26.5"
    names = {"subscribers1", "subscribers24", "paced24", "card"} if kind == "ui" else {"1920", "3840"}
    assert set(data["samples"]) == names
    for table in data["samples"].values():
        assert len(table) == 100
        for row in table:
            assert len(row) == 7 and all(type(v) is int and 0 <= v < 2**63 for v in row)
            assert row[0] >= row[1] > 0 and min(row[2], row[4], row[5]) > 0
    if kind == "media":
        assert data["former"] == CONTROL and re.fullmatch("[0-9a-f]{64}", data["source"])
        for mode in ["native", "former"]:
            table = data["gif"][mode]
            assert len(table) == 8 and all(len(row) == 5 and all(type(v) is int and v > 0 for v in row) for row in table)
            quality = data["check"][mode]
            assert 0 < quality["ssim"] <= 1 and quality["frames"] == 225 and abs(quality["seconds"] - 15) < 0.02


def quantiles(series, divisor=1):
    values = sorted(series)
    levels = [.5, .95, .99, 1] if len(values) >= 100 else [.5, 1]
    return "/".join(f"{values[math.ceil(q * len(values)) - 1] / divisor:.3f}" for q in levels)


def summarize(data):
    validate(data, data["kind"])
    for label, table in (data["samples"] | data.get("gif", {})).items():
        gif = label in {"native", "former"}
        scales = [1e6, 1e6, 2**20, 2**20, 1024] if gif else [
            1e6, 1e6, 1e6, 1e6, 2**20, 2**20, 1 if data["kind"] == "ui" else 1024]
        print(label, *(quantiles(series, scale) for series, scale in zip(zip(*table), scales, strict=True)))
    if "check" in data:
        print(data["check"])


def verify():
    expected = {"ui-before.json", "ui.json", "capture.json", "desktop-before.jsonl", "desktop.jsonl"}
    known = {}
    for line in (ARCHIVE / "SHA256SUMS").read_text().splitlines():
        hash_, filename = line.split()
        assert filename not in known
        known[filename] = hash_
    assert set(known) == expected
    for filename, hash_ in known.items():
        path = ARCHIVE / filename
        assert not path.is_symlink() and digest(path.read_bytes()) == hash_
        print(filename)
        if filename.endswith("json"):
            data = json.loads(path.read_bytes())
            validate(data, "media" if filename == "capture.json" else "ui")
            summarize(data)
        else:
            rows = [json.loads(s) for s in path.read_text().splitlines()]
            assert len(rows) == 2
            for row in rows:
                assert row["native"] == row["combined"] and set(row["components"]) == {"wm", "bar"}
                for name, stats in [("combined", row["combined"]), *row["components"].items()]:
                    assert stats["samples"] == 241 and 59 < stats["elapsedSeconds"] < 75
                    print(name, "MiB/direct/reaped/interrupts/pkg",
                          *(round(v, 3) for v in [stats["combinedFootprintBytes"]["p50"] / 2**20,
                                                 stats["cpuPercentOfOneCore"], stats["reapedChildCPUPercentOfOneCore"],
                                                 stats["interruptWakeupsPerSecond"], stats["packageIdleWakeupsPerSecond"]]))
    print("PASS · suite evidence integrity and workloads. No latency or power gate inferred.")


if __name__ == "__main__":
    os.umask(0o077)
    if len(sys.argv) == 3 and sys.argv[1] == "--measure" and sys.argv[2] in {"ui", "media"}:
        measure(sys.argv[2])
    elif sys.argv[1:] == ["--verify"]:
        verify()
    else:
        sys.exit("Use --measure ui, --measure media or --verify")
