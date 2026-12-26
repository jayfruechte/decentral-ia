"""Exercise the proposed iPhone contract at a38518a against real desktop storage."""

import json
from pathlib import Path

import pytest

from station import signing
from station.followups import parse
from station.store import Store

V = json.loads(
    (Path(__file__).parent / "message-format/follow-up-vectors.json").read_text(
        encoding="utf8"
    )
)


def test_wire():
    for item in V["valid"]:
        assert parse(item["text"]) == tuple(
            item[k] for k in ("word", "tag", "reference", "details")
        )
    assert not any(map(parse, V["chat"]))
    assert parse(V["sizes"]["fits"])
    assert not parse(V["sizes"]["tooLong"])


@pytest.mark.parametrize("case", V["cases"], ids=lambda c: c["name"])
def test_attach_after_restart(tmp_path, case):
    path = tmp_path / "store"
    s = Store(path)
    for step in case["steps"]:
        if "companion" in step:
            s.companion(step["from"], bytes.fromhex(step["companion"]))
        else:
            s.add(step["text"], "Mesh", f"{step['from']}/{step['packet']}")
        s.entries()
    s.db.close()
    s = Store(path)
    rows = {r["id"]: r for r in s.entries()}
    linked = [r for r in rows.values() if r.get("parent")]
    expected = case["attachedTo"]
    assert len(linked) == int(expected is not None)
    if linked:
        parent = rows[linked[0]["parent"]]
        assert parent["packet"].endswith(f"/{expected}")
        assert parent["kind"] == "ROAD"
        assert parent["status"] == "Pending"
        assert parent["followUps"][0]["id"] == linked[0]["id"]
        assert linked[0]["packet"].endswith("/10")


@pytest.mark.parametrize("early", [True, False])
def test_proofs_and_repeats(early):
    s = Store(":memory:")
    report = V["report"]
    rid = s.add(report["text"], "Mesh", f"{report['from']}/{report['packet']}")
    s.companion(report["from"], bytes.fromhex(report["companion"]))
    s.update(rid, "Verified")
    before = s.entries()[0]
    for i, item in enumerate(V["valid"] + [V["wrongCompanion"]]):
        if "companion" not in item:
            continue
        frame = bytes.fromhex(item["companion"])
        for node in [8, 9]:
            if early:
                s.companion(node, frame)
            s.add(item["text"], "Mesh", f"{node}/{i}")
            if not early:
                s.companion(node, frame)
            r = s.entries()[0]
            assert r["signer"] == item.get("signer")
            assert r["observed"] == item.get("observed")
            assert r["lat"] is None
    after = s.entries()[-1]
    # Three distinct signed updates. Wrong-text proofs remain independent unsigned messages.
    assert len(after.pop("followUps")) == 5
    assert after == before


def test_desktop_send():
    s = Store(":memory:")
    s.contacts.key, _ = signing.create("Sample", "disposable phrase")
    s.add("#ROAD NOLOC | Closure", "You", delivery="Queued")
    s.dispatch(lambda _: "Simulated", lambda: "4/77")
    report = s.entries()[0]
    assert report["target"] == "ROAD @!00000004-0000004d"
    body = "Ended " + report["target"] + " | Moved to 41.70,-93.70"
    s.add(body, "You", signed=True, delivery="Queued")
    sent = []
    for _ in range(2):
        assert s.dispatch(lambda data: sent.append(data) or "Simulated")
    proof = signing.verify(sent[1])
    assert signing.matches(sent[0], proof)
    assert proof[3] == (signing.MISSING,) * 2
    assert s.entries()[0]["parent"] == report["id"]
    assert s.entries()[-1]["lat"] is None
