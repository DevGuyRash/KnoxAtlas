#!/usr/bin/env python3
"""Check the recorded two-client native inventory journey without a game oracle."""

import argparse
import json
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("state", type=Path)
args = parser.parse_args()
state = args.state.resolve()
report = {
    name: json.loads((state / name).read_text())
    for name in [
        "native-account-roles.json",
        "archive-doctor.json",
        "subject-before-peer-deposit.json",
        "subject-revisited-peer-deposit.json",
        "subject-away-during-removal.json",
        "subject-revisited-peer-removal-settled.json",
        "memory-search-published.json",
    ]
}
roles = report["native-account-roles.json"]["accounts"]
assert len(roles) == 2 and {r["roleName"] for r in roles} == {"user"}
doctor = report["archive-doctor.json"]
assert doctor["serverChecksum"] and all(
    not r["mismatches"] and r["executableServerLua"] == 0 for r in doctor["packageTrees"]
)
before = report["subject-before-peer-deposit.json"]
assert before["confirmedActions"] == 0 and before["journal"][0]["baseline"]["count"] == 0
added = next(r for r in report["subject-revisited-peer-deposit.json"]["memory"] if r["kind"] == "memory_container")[
    "properties"
]["lastChange"]
assert added["addedById"] == {"Base.Bowl": 1} and added["removed"] == 0
assert added["classification"] == "new_contents_observed_cause_uncertain"
assert added["sync"] == "stabilized" and added["learning"]["accepted"] is False
away = report["subject-away-during-removal.json"]
assert any(
    r["kind"] == "remembered_item" and r["properties"]["itemId"] == "Base.Bowl" and r["properties"]["count"] == 1
    for r in away["memory"]
)
removed = next(
    r for r in report["subject-revisited-peer-removal-settled.json"]["memory"] if r["kind"] == "memory_container"
)["properties"]["lastChange"]
assert removed["removedById"] == {"Base.Bowl": 1} and removed["added"] == 0
assert removed["classification"] == "net_removals_observed" and removed["learning"]["accepted"] is False
published = report["memory-search-published.json"]
assert (
    published["mode"] == "Memory"
    and published["results"]["queryText"] == ""
    and published["results"]["pending"] is False
)
assert {r["kind"] for r in published["results"]["rows"]} == {"memory_visit", "memory_container"}
for name in [
    "peer/peer-fridge-deposited.png",
    "subject/subject-sees-deposit.png",
    "peer/peer-removed-bowl.png",
    "subject/subject-sees-removal.png",
    "subject/memory-published.png",
    "subject/memory-inspector.png",
]:
    assert (state / name).is_file(), name
before_descriptor = json.loads((state / "descriptor-before-second-reconnect.json").read_text())["current"]
after_descriptor = json.loads((state / "descriptor-after-second-reconnect.json").read_text())["current"]
assert before_descriptor["descriptorId"] == after_descriptor["descriptorId"] == 36
assert after_descriptor["roleName"] == after_descriptor["accessLevel"] == "user" and after_descriptor["godMode"] is True
first_tick = json.loads((state / "subject-first-tick-second-reconnect.json").read_text())
latest = max(
    json.loads(p.read_text())["generation"] for p in (state / "private-before-second-reconnect").rglob("memory.*.json")
)
assert first_tick["memoryGeneration"] == latest == 34
rules = json.loads((state / "subject-after-rules-reconnect.json").read_text())["rules"]
expected = json.loads((state / "oracle-rules-change.json").read_text())["after"]
assert all(
    rules["properties"][key]["value"] == expected[native]
    for key, native in [
        ("intervalHours", "HoursForLootRespawn"),
        ("threshold", "MaxItemsForLootRespawn"),
        ("constructionPreventsLootRespawn", "ConstructionPreventsLootRespawn"),
        ("safehousePreventsLootRespawn", "SafehousePreventsLootRespawn"),
    ]
)
assert rules["locationEligibility"]["verified"] is False and rules["coverage"]["fullEligibilityVerified"] is False
print(
    json.dumps(
        {
            "status": "passed",
            "archiveSha256": doctor["archiveSha256"],
            "scope": "native ordinary dedicated two-client deposit/removal and memory publication; recorded screenshots require visual review",
            "reconnectSafetyFixture": "server-console god mode, native user role preserved; health and damage excluded",
            "doesNotQualify": [
                "all T14/T15 cases",
                "delayed or duplicate synchronization",
                "furniture replacement",
                "natural respawn inference",
                "hosted sessions",
                "final artifact after later fixes",
            ],
        },
        indent=2,
    )
)
