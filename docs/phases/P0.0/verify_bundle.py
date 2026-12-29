"""Check the draft from any directory. No desktop or network access."""

import hashlib
import json
import re
from copy import deepcopy
from pathlib import Path

from jsonschema import Draft202012Validator

PHASE = Path(__file__).resolve().parent
ROOT = PHASE.parents[2]
CONTRACTS = ROOT / "contracts"
# Historical logical path in SHA256SUMS stays SPEC.md. Its original bytes live beside the current specification.
DRAFT = ROOT / "SPEC-0.1.0.md"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_inventory():
    inputs = [ROOT / "SPEC.md", ROOT / "docs/ontology/glossary.md"]
    inputs += [p for p in CONTRACTS.rglob("*") if p.is_file()]
    expected = [
        f"{hashlib.sha256((DRAFT if p == ROOT / 'SPEC.md' else p).read_bytes()).hexdigest()}  {p.relative_to(ROOT)}"
        for p in sorted(inputs)
    ]
    require((PHASE / "SHA256SUMS").read_text().splitlines() == expected,
            "Review inputs differ from the draft inventory")
    return len(inputs)


def check_documents():
    docs = sorted(ROOT.glob("*.md"))
    for folder in (ROOT / "docs", ROOT / "deltas", CONTRACTS):
        docs.extend(folder.rglob("*.md"))
    for doc in docs:
        for target in re.findall(r"\]\(([^)]+)\)", doc.read_text()):
            if target.startswith("https://"):
                continue
            name, _, anchor = target.partition("#")
            linked = (doc.parent / name).resolve() if name else doc
            require(linked.is_relative_to(ROOT) and linked.is_file(),
                    f"Broken link in {doc.name}: {target}")
            if anchor:
                headings = re.findall(r"^#+ (.+)$", linked.read_text(), re.M)
                slugs = {re.sub(r"[^\w -]", "", h.lower()).replace(" ", "-") for h in headings}
                require(anchor in slugs, f"Missing heading: {target}")
    for n in range(7):
        phase = PHASE.parent / f"P0.{n}"
        for part in range(1, 7):
            require(len(list(phase.glob(f"{part:02}-*.md"))) == 1,
                    f"{phase.name} requires one part {part}")
    spec = DRAFT.read_text()
    matrix = (PHASE / "traceability.md").read_text()
    ids = set(re.findall(r"^\| (HAL-\d+) \|", spec, re.M))
    require(ids and ids == set(re.findall(r"^\| (HAL-\d+) \|", matrix, re.M)),
            "Requirements and coverage differ")
    return len(docs)


def replay(trace):
    """Reference expectations for synthetic full snapshots only."""
    state = dict(epoch=1, sequence=0, quality="unavailable", view=None)
    for step, row in enumerate(trace["steps"], 1):
        event = row["input"]
        epoch = event["epoch"]
        if event["kind"] == "reconnect":
            require(epoch == state["epoch"] + 1, f"Invalid reconnect at {step}")
            state = dict(epoch=epoch, sequence=0, quality="unavailable", view=None)
        else:
            require(epoch <= state["epoch"], f"Unexpected future epoch at {step}")
            if epoch == state["epoch"] and event["sequence"] > state["sequence"]:
                state["sequence"] = event["sequence"]
                if event["kind"] == "snapshot":
                    view = event["view"]
                    require(view["focused"] in view["visible"], f"Invisible focus at {step}")
                    state.update(quality="verified", view=view)
                elif state["view"] is not None:
                    state["quality"] = "stale"
        require(state == row["expected"], f"Incorrect expected state at {step}")


def check_trace():
    schema = json.loads((CONTRACTS / "schemas/observations-v1.schema.json").read_text())
    trace = json.loads((CONTRACTS / "examples/observations-v1.json").read_text())
    Draft202012Validator.check_schema(schema)
    validator = Draft202012Validator(schema)
    validator.validate(trace)
    replay(trace)
    invalid = [
        ("workspace outside bank", {"visible": [1, 21]}),
        ("reversed banks", {"visible": [12, 3]}),
        ("duplicate occupancy", {"occupied": [1, 1]}),
        ("unexpected content", {"title": "synthetic"}),
    ]
    for case, update in invalid:
        bad = deepcopy(trace)
        bad["steps"][1]["input"]["view"].update(update)
        require(not validator.is_valid(bad), f"Accepted {case}")
    semantic = [
        (1, "input", {"epoch": 2}),
        (1, "input", {"view": dict(focused=2, visible=[1, 12], occupied=[])}),
        (3, "expected", trace["steps"][1]["expected"]),
        (5, "expected", {"quality": "verified"}),
        (7, "expected", trace["steps"][2]["expected"]),
    ]
    for index, field, change in semantic:
        bad = deepcopy(trace)
        bad["steps"][index][field].update(change)
        validator.validate(bad)
        try:
            replay(bad)
        except ValueError:
            continue
        raise ValueError(f"Failed to reject altered {field} at {index + 1}")
    return len(trace["steps"]), len(invalid) + len(semantic)


if __name__ == "__main__":
    inputs = check_inventory()
    docs = check_documents()
    steps, rejected = check_trace()
    print(f"PASS: {inputs} hashed inputs, {docs} documents, 7 phase packages, "
          f"{steps} observation steps, {rejected} rejected mutations")
