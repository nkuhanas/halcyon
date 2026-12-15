"""Offline review of discovery artifacts. No desktop, network or source checkouts."""

import json
from pathlib import Path
import re

from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parent
DOTFILES = "9abd2be28bbf3d4cd13c1584ccbf20607945782a"


def require(test, failure):
    if not test:
        raise ValueError(failure)


def read_json(path):
    return json.loads((ROOT / path).read_text())


def report(i):
    path, = ROOT.glob(f"P0-{i:02}-*.md")
    return path.read_text()


def register(text, prefix, count):
    ids = re.findall(rf"^\| {prefix}(\d+)\b", text, re.M)
    require(ids == [f"{i:02}" for i in range(1, count + 1)], f"{prefix} coverage")


def documents():
    index = (ROOT / "README.md").read_text()
    for i in range(1, 9):
        require(report(i).startswith(f"# P0-{i:02} · ") and f"(P0-{i:02}-" in index,
                f"Missing report {i}")
    register(report(2), "C", 74)
    register(report(8), "D", 22)
    for line in report(2).splitlines():
        if re.match(r"^\| C\d", line):
            fields = [field.strip() for field in line.strip("|").split("|")]
            require(len(fields) == 8 and all(fields), line)
            require(" → " in fields[1] and re.match(r"^(S[0-4]|—)", fields[1]), line)
            require(re.search(r" → (S[0-4]|retired)", fields[1]), line)
            require(re.match(r"^[HML] ", fields[-1]), line)
    for path in ROOT.rglob("*.md"):
        width = None
        for n, line in enumerate(path.read_text().splitlines(), 1):
            if not line.startswith("|"):
                width = None
                continue
            cells = re.split(r"(?<!\\)\|", line)
            width = width or len(cells)
            require(len(cells) == width and not cells[-1], f"Table {path.name}:{n}")
    reference = (ROOT / "evidence/reference.md").read_text()
    require(all(DOTFILES in text for text in (reference, report(1), report(5), index)),
            "Reference revision mismatch")
    chords = re.findall(r"^\| `([a-z-]+f\d+)` \| (.+?) \| `", reference, re.M)
    require(len(chords) == len(set(chord for chord, _ in chords)) == 56, "Key transport set")
    require(sum(len(re.findall(r"(?:^|, )\d+ ", desc)) for _, desc in chords) == 83, "Emissions")
    require(sum(map(int, re.findall(r"^- `[^`]+` \((\d+)\)", reference, re.M))) == 178,
            "Reference entry count")
    require(re.findall(r"^\| (\d+) \| (\d+) \|", reference, re.M)
            == [("177", "179"), ("177", "180"), ("525", "533")], "Precedence scan")
    manifest = (ROOT / "evidence/upstream.md").read_text()
    projects = re.findall(r"^\| \[[^]]+\]\(https://github.com/([^/]+/[^)]+)\)", manifest, re.M)
    require(len(set(projects)) == len(projects) == 12, "Project coverage")
    for project in projects:
        base = "https://github.com/" + project
        pins = re.findall(re.escape(base) + "/tree/([0-9a-f]{40})", manifest)
        require(len(pins) >= 2 and f"{base}/blob/{pins[0]}/" in report(3),
                f"Missing examined and development sources for {project}")
    print("8 reports, 74 capability rows, 22 decisions, 12 upstream comparisons")
    print("178 reference entries, 56 distinct chords, 83 emissions, 3 structural overlaps")


def aggregates():
    summary = report(5)
    queries = read_json("evidence/queries.json")
    for label, row in queries.items():
        require(row["attempts"] == row["nonempty"] == 40, label)
        require(0 < row["median_ms"] <= row["p95_ms"] <= row["max_ms"], label)
        triple = " | ".join(str(row[k]) for k in ("median_ms", "p95_ms", "max_ms"))
        require(f"| {triple} |" in summary, label)
    require(len(queries) == 4, "Read coverage")
    glue = read_json("evidence/glue.json")
    for label, case in glue.items():
        require(case["samples"] == 20 and case["calls"] == [len(case["trace"])], label)
        require(f"| {case['calls'][0]} | {case['median_ms']} | {case['p95_ms']} |" in summary, label)
    race = glue["race"]["trace"]
    i = race.index("eval workspace 9 && move-mouse monitor-force-center")
    require(race[i:].count("workspace 3") == 2 and race[-1] == "focus --window-id 30",
            "Lost the launch race counterexample")
    splits = read_json("evidence/splits.json")
    expected = {
        "wide-left": ("h_tiles", "left"), "wide-midpoint": ("h_tiles", None),
        "square-left": ("h_tiles", "left"), "square-midpoint": ("h_tiles", None),
        "tall-above": ("v_tiles", "up"), "tall-midpoint": ("v_tiles", None),
        "prior-focus": ("v_tiles", "up"), "new-focus": ("v_tiles", "up"),
        "explicit-anchor": ("h_tiles", "left"), "stale-anchor": ("v_tiles", "up"),
        "failed-join": (None, None), "failed-join-without-focus": (None, None),
    }
    require(len(splits) == len(expected) and {r["name"] for r in splits} == expected.keys(),
            "Insertion fixture coverage")
    for row in splits:
        name = row["name"]
        layout, swap = expected[name]
        require(row["layouts"] == ([layout] if layout else []), name)
        require(row["swaps"] == ([swap] if swap else []), name)
        require(row["focusRequests"] == int(name != "failed-join-without-focus"), name)
        require(row["status"] == (7 if name.startswith("failed-join") else 0), name)
    print("12 insertion cases including explicit anchor divergence and focus after failure")
    yazi = read_json("evidence/yazi.json")
    require(yazi["build"] == "26.8.15" and yazi["trialsPerMode"] == 3, "Yazi sample")
    single = yazi["singleTab"]
    require(single["--cold"]["Cold chooser returned first row: True"] == 3
            and single["--default"]["Cold chooser returned target: True"] == 3
            and single["--missing"].get(
                "Missing file, last hover on absent: True chooser returned absent: True file exists: False") == 3,
            "Chooser evidence")
    for flag in ("repeat", "--wait-load"):
        require(any(key.startswith("PASS ") and n == 3 for key, n in single[flag].items()), flag)
    for flag, accepts in (("--tabs", 3), ("--exec-tabs", 0)):
        row = yazi["twoTabs"][flag]
        require(row["warmTargetHover"] == row["coldTargetCD"] == row["coldActiveLoad"] == 3
                and row["invalidTextActiveCD"] == row["exitCwdAtDestination"] == 3
                and row["coldTargetLoad"] == row["coldTargetHover"] == row["changedActiveTab"] == 0
                and row["unknownNumberCD"] == 0 and row["unknownNumberAccepted"] == accepts, flag)
    print("7 Yazi modes including dummy entries, inactive tabs and invalid selectors")
    general = read_json("evidence/process-sample.json")
    quiet = read_json("evidence/quiet.json")
    groups = general["groups"]
    require(general["samples"] == 481 and len(quiet["bins"]) == 4, "Sampling coverage")
    require(groups["bar descendants except aerospace"]["pids_seen"] == 261, "Descendant sample")
    for name, row in quiet["bins"].items():
        require(row["count"] == 206 and row["duration"] == 205.99, "Quiet observation")
        data = groups[name]
        values = (data["continuous_cpu_pct_one_core"], data["median_group_rss_mib"],
                  row["mean_pct_one_core"], row["median_mib"])
        require("| " + " | ".join(map(str, values)) + " |" in summary, name)
    print("Recorded query, launcher, process and quiet aggregates agree with the report")


def reveal_case(events):
    """Small review oracle for the example, not a Yazi client or a production reducer."""
    state = "ready"
    edges = {
        ("ready", "cd"): "changing",
        ("changing", "otherTabLoaded"): "changing",
        ("target", "fileGone"): "partial",
        ("changing", "loaded"): "loaded",
        ("loaded", "emit"): "sent",
        ("sent", "accepted"): "sent",
        ("sent", "hoverOther"): "other",
        ("other", "hoverTarget"): "target",
        ("sent", "hoverTarget"): "target",
        ("target", "confirmed"): "verified",
        ("other", "readbackMismatch"): "partial",
    }
    for event in events:
        if state == "ready" and event == "unknownTab":
            return "staleTarget"
        if event in ("deadline", "peerLost", "revoked"):
            return "denied" if state == "ready" and event == "revoked" else "uncertain"
        if event in ("humanInput", "tabChanged", "cancel"):
            if state != "ready":
                return "partial"
            return "cancelled" if event == "cancel" else "superseded"
        state = edges.get((state, event), "invalid")
        if state == "invalid":
            break
    return state


def example():
    obj = read_json("examples/reveal.json")
    desc, req = obj["descriptor"], obj["request"]
    require(desc["id"] == req["action"] == "files.reveal" and desc["version"] == req["version"],
            "Action identity")
    require(0 < req["deadlineMs"] <= desc["timeoutMs"], "Deadline")
    for field in ("effects", "preconditions", "grants", "verification", "retry", "cancellation", "failures"):
        require(desc[field], f"Empty {field}")
    for schema in ("input", "verifiedResult"):
        Draft202012Validator.check_schema(desc[schema])
    args = Draft202012Validator(desc["input"])
    result = Draft202012Validator(desc["verifiedResult"])
    args.validate(req["arguments"])
    require(set(req["ifMatch"]) == {req["arguments"][k] for k in ("tab", "session", "file")},
            "Revision scope")
    receipt = obj["verified"]["result"]
    result.validate(receipt)
    require(req["arguments"].items() <= receipt.items(), "Different target verified")
    require(not result.is_valid(dict(receipt, hoverVerified=False)), "Unchecked hover")
    require(not result.is_valid(dict(receipt, selectionChanged=True)), "Selection changed")
    require(not result.is_valid(dict(receipt, sameTabLoadVerified=False)), "Wrong tab")
    require(not result.is_valid(dict(receipt, fileIdentityRechecked=False)), "Unchecked file")
    for bad in obj["invalidArguments"]:
        require(not args.is_valid(bad), "Accepted an invalid call")
    require(len(obj["invalidArguments"]) == 6 and len(obj["cases"]) == 16, "Example coverage")
    for case in obj["cases"]:
        require(reveal_case(case["events"]) == case["expect"], case["name"])
    print("Synthetic reveal request/receipt, 10 negative schema checks, 16 event sequences")


if __name__ == "__main__":
    documents()
    aggregates()
    example()
