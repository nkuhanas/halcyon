"""Extra overload experiment. Vary only the offer rate of a scratch copy of the stress fixture."""

from pathlib import Path
import contextlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
RATES = (10000, 25000, 50000, 100000, 250000, 500000)


def study(work):
    env = {k: v for k, v in os.environ.items() if not k.startswith("HAL_LAB_")}
    env.update(
        MACOSX_DEPLOYMENT_TARGET="26.0",
        CARGO_NET_OFFLINE="true",
        CARGO_TARGET_DIR=str(work / "target"),
        CARGO_HOME=str(work / "cargo"),
        SDKROOT=subprocess.check_output(
            ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True
        ).strip(),
    )
    for pattern in ("*.rs", "Cargo.*", "Lab.h", "Meter.c", "Feed.c", "Events.swift", "Graph.swift"):
        for path in HERE.glob(pattern):
            shutil.copyfile(path, work / path.name)
    with contextlib.chdir(work):
        # Preserve original qualification binaries and all other scale dimensions.
        for file, old, new in [
            (
                "events.rs",
                "let rate = [100, 1000, 10000][tier];",
                "let rate: usize = std::env::args().nth(3).unwrap().parse().unwrap();",
            ),
            (
                "Events.swift",
                "let maximum = flood ? 60000 : scale.rate * 2",
                "let value=Int(CommandLine.arguments[3])!\n        let maximum = flood ? 60000 : value * 2",
            ),
            ("Events.swift", "Int32(scale.rate)", "Int32(value)"),
        ]:
            src = Path(file).read_text()
            if src.count(old) != 1:
                raise ValueError("source drift")
            Path(file).write_text(src.replace(old, new))
        for name in ("Feed", "Meter"):
            subprocess.run(["xcrun", "clang", "-O3", "-c", name + ".c"], env=env, check=True)
        env["RUSTFLAGS"] = f"-Dwarnings -C link-arg={work}/Meter.o -C link-arg={work}/Feed.o"
        subprocess.run(["cargo", "build", "--locked", "--offline", "--release"], env=env, check=True)
        subprocess.run(
            [
                "xcrun",
                "swiftc",
                "-swift-version",
                "6",
                "-strict-concurrency=complete",
                "-O",
                "-whole-module-optimization",
                "-parse-as-library",
                "-warnings-as-errors",
                "-import-objc-header",
                "Lab.h",
                "Graph.swift",
                "Events.swift",
                "Meter.o",
                "Feed.o",
                "-o",
                "events",
            ],
            env=env,
            check=True,
        )
        for rep in range(3):
            for k in range(len(RATES)):
                idx = (k + 2 * rep) % len(RATES)
                rate = RATES[idx]
                names = ["./events", "./target/release/rustcore"]
                if (rep + idx) % 2:
                    names.reverse()
                for name in names:
                    blob = subprocess.check_output([name, "2", "paced", str(rate)], timeout=10, env=env)
                    rows = [json.loads(line) for line in blob.splitlines()]
                    if rows[0]["ops"] + rows[0]["drops"] != 2 * rate or rows[0]["high"] > 256:
                        raise ValueError("accounting mismatch")
                    for row in rows:
                        yield dict(row, variant=Path(name).name, tier=2, trial=rep, mode=str(rate))


if __name__ == "__main__":
    out = Path(sys.argv[1]).resolve()
    dest = out / "sweep.pending"
    with tempfile.TemporaryDirectory(dir=out) as work, dest.open("x") as f:
        for row in study(Path(work)):
            f.write(json.dumps(row, separators=(",", ":")) + "\n")
    dest.replace(out / "sweep.jsonl")
