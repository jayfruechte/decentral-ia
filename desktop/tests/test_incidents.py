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


def suggestions(s, rid):
    return next(r for r in s.entries(rid) if r["id"] == rid)["suggestions"]


def test_group_boundaries_and_exclusions():
    s = Store(":memory:")

    def add(tag, latitude, dt):
        return s.add(f"#{tag} {latitude},-93.625 | Drill", now=100000 + dt)

    a = add("BLOCK", 41.60 + 0.00001, 0)
    b = add("block", 41.602, 7200)
    add("BLOCK", 41.601, 7201)
    add("BLOCK", 41.603, 1)
    add("OTHER", 41.601, 1)
    sos = add("SOS", 41.601, 1)
    assert suggestions(s, a) == [b]
    assert not suggestions(s, sos)
    with pytest.raises(ValueError):
        s.group(a, "group", sos)
    s.expiry(1, "OTHER")
    assert not suggestions(s, a)
    with pytest.raises(ValueError):
        s.group(a, "group", b)


def test_group_anchor_and_memory(tmp_path):
    path = tmp_path / "map"
    s = Store(path)
    a, b, c, d = [
        s.add(f"#FIRE 41.60{i},-93.625 | Drill", now=100000 + i) for i in (0, 2, 4, 1)
    ]
    s.update(b, "Verified")
    s.group(a, "group", b)
    assert c not in suggestions(s, b)
    assert d in suggestions(s, b)
    s.group(b, "apart", d)
    s.db.close()
    s = Store(path)
    assert d not in suggestions(s, a)
    s.group(b, "remove")
    assert c in suggestions(s, b) and a not in suggestions(s, b)
    assert not suggestions(s, d)
    assert not any(r["incident"] for r in s.entries())
    assert next(r for r in s.entries() if r["id"] == b)["status"] == "Verified"


def test_group_sources_recount_after_late_proof_contact_and_revocation():
    from station import signing

    store = Store(":memory:")
    body = "#ROAD 41.60,-93.62 | Drill"
    key = signing.Ed25519PrivateKey.generate()
    first, proof = signing.sign(key, body)
    second, other_proof = signing.sign(key, body)
    rid = store.add(first, "Mesh", "5/1")
    for packet, text in [("5/2", body), ("6/3", second), ("7/4", body), ("7/5", body)]:
        store.group(rid, "group", store.add(text, "Mesh", packet))

    def counts():
        rows = store.entries()
        assert all(
            r["status"] == "Pending" and r["sources"] == rows[0]["sources"]
            for r in rows
        )
        return rows[0]["sources"]

    assert counts()["radios"] == 3
    store.companion(5, proof)
    store.companion(6, other_proof)
    assert counts() == dict(
        mine=False, contacts=0, other=1, radios=1, revoked=0, unidentified=0
    )
    code = signing.card(key, "Demo")
    pk = signing.public(key).hex()
    store.contacts.act("confirm", code=code, pk=pk)
    assert counts()["contacts"] == 1 and counts()["other"] == 0
    store.contacts.act("revoke", pk=pk)
    assert counts() == dict(
        mine=False, contacts=0, other=0, radios=1, revoked=1, unidentified=0
    )


def test_group_sources_local_and_missing_transport():
    store = Store(":memory:")
    body = "#ROAD 41.60,-93.62 | Drill"
    rid = store.add(body, "You")
    store.group(rid, "group", store.add(body, "You"))
    store.group(rid, "group", store.add(body, "Mesh"))
    store.group(rid, "group", store.add(body, "Mesh", "9/1", radio_signed=True))
    assert store.entries()[0]["sources"] == dict(
        mine=True, contacts=0, other=0, radios=1, revoked=0, unidentified=1
    )
