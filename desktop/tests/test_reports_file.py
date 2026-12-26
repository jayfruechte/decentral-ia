import json
import time
from pathlib import Path

import pytest

from station import incidents, reports_file as files
from station.store import Store

vectors = json.loads(
    (
        Path(__file__).resolve().parents[2]
        / "docs/message-format/reports-file-vectors.json"
    ).read_text(encoding="utf8")
)


@pytest.mark.parametrize("v", vectors["files"], ids=lambda v: v["name"])
def test_exchange(v):
    s = Store(":memory:")
    data = v["file"].encode()
    preview = files.receive(s, data)
    assert not s.entries()
    assert files.receive(s, data, True) == preview
    assert (preview["added"], preview["skipped"]) == (v["kept"], v["skipped"])
    assert sorted(
        int(r["packet"].split("/")[1]) for r in s.entries() if r["signer"]
    ) == sorted(v["signedPackets"])
    assert files.receive(s, data, True)["alreadyHere"] == v["kept"]
    assert incidents.sources(s.entries(), None)["radios"] == 0
    assert all(r["origin"] == "File" for r in s.entries())


@pytest.mark.parametrize("bad", vectors["refuse"])
def test_refuse(bad):
    with pytest.raises(ValueError):
        files.receive(Store(":memory:"), bad.encode(), True)


@pytest.mark.parametrize("same", [True, False])
def test_local_only_and_radio_precedence(same):
    a, b = Store(":memory:"), Store(":memory:")
    body = "#FIRE HERE | smoke"
    a.add(body, "Mesh", "9/8")
    a.add("secret", "Mesh", "9/7")
    a.add("#ROAD HERE | private", "Mesh", "9/6")
    a.db.execute("update entries set status='Declined' where packet='9/6'")
    doc = files.export(a, 24, "Test")
    assert len(doc["messages"]) == 1
    doc["messages"][0]["heard"] = 20000000000
    data = json.dumps(doc).encode()
    files.receive(b, data, True)
    (first,) = b.entries()
    assert first["created"] <= time.time() and first["lat"] is None
    assert not files.export(b, 24, "Test")["messages"]
    b.db.execute("update entries set status='Verified'")
    text = body if same else "#FIRE HERE | different"
    b.add(text, "Mesh", "9/8")
    files.receive(b, data, True)
    (row,) = b.entries()
    assert row["body"] == text and row["origin"] == "Mesh"
    assert row["status"] == ("Verified" if same else "Pending")
