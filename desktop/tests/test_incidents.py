import time
import pytest
from station.store import Store


def test_expiration(tmp_path):
    path = tmp_path / "map"
    s = Store(path)
    rid = s.add("#FIRE 41.60,-93.62 | Drill", now=time.time() - 7201)
    assert not s.entries()[0]["expired"]
    s.expiry(1, "ALL")
    assert s.entries()[0]["expired"]
    s.expiry(0, "FIRE")
    assert s.entries()[0]["expires"] is None
    s.expiry(1, rid=rid)
    s.expiry(None, "FIRE")
    s.db.close()
    s = Store(path)
    assert s.entries()[0]["expires"] == pytest.approx(time.time() + 3600, abs=2, rel=0)
    s.expiry(None, rid=rid)
    assert s.entries()[0]["expired"]
    with pytest.raises(ValueError):
        s.expiry(2, "ALL")


def test_review():
    s = Store(":memory:")
    rid = s.add("#ROAD 41.60,-93.62 | Drill")
    s.update(rid, "Accepted", note="heard only")
    (row,) = s.entries()
    assert (
        row["status"] == "Accepted"
        and row["source"] == "Unsigned"
        and row["review"] == "heard only"
    )
    s.update(rid, "Pending")
    assert not s.entries()[0]["review"]
    sos = s.add("#SOS", now=time.time() - 9000)
    s.expiry(1, "ALL")
    assert not s.entries()[0].get("expired")
    with pytest.raises(ValueError):
        s.expiry(1, rid=sos)
    with pytest.raises(ValueError):
        s.update(sos, "Accepted")
