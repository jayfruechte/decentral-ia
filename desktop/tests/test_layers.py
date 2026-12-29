import json
from pathlib import Path

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from fastapi.testclient import TestClient

from station import layers as L
from station import signing as sig
from station.api import make_app
from station.store import Store

V = json.loads(
    (
        Path(__file__).resolve().parents[2]
        / "docs/message-format/shared-layers-vectors.json"
    ).read_text(encoding="utf-8")
)
FILES = {v["name"]: v["file"].encode() for v in V["accept"]}
FIRST = FILES["note, line and area"]
LATER = FILES["later revision"]
OTHER = FILES["same revision, other content"]
A, B = [41600000, -93625000], [41601000, -93625000]


@pytest.fixture
def store():
    return Store(":memory:")


def sketch(store, title, points=((-93.625, 41.6), (-93.625, 41.601)), kind="line"):
    with store.lock, store.db:
        store.db.execute(
            "insert into private_map(kind,title,points) values(?,?,?)",
            (kind, title, json.dumps(points)),
        )
        return next(m["uid"] for m in store.sync.marks() if m["title"] == title)


@pytest.mark.parametrize("v", V["accept"], ids=lambda v: v["name"])
def test_accepts_examples(v):
    pk, _, content = L.open_file(v["file"].encode())
    assert content == v["content"]
    assert pk.hex() in (V["key"], V["otherKey"])


@pytest.mark.parametrize("v", V["refuse"], ids=lambda v: v["name"])
def test_refuses_examples(v):
    with pytest.raises(ValueError) as problem:
        L.open_file(v["file"].encode())
    assert str(problem.value)


def test_limits():
    key = Ed25519PrivateKey.generate()
    long = dict(kind="line", title="x", points=[[41600000 + i, -93625000] for i in range(500)])
    L.seal(key, "0" * 32, 1_800_000_000, "Fits", [long] * 40)
    with pytest.raises(ValueError):
        L.seal(key, "0" * 32, 1_800_000_000, "Doesn't", [long] * 41)
    with pytest.raises(ValueError, match="2 MB"):
        L.open_file(b" " * 2_000_001)


def test_looking_saves_nothing_and_revisions(store):
    assert store.layers.receive(FIRST)["state"] == "new"
    assert not store.layers.listing()
    assert store.layers.receive(FIRST, True)["saved"]
    assert store.layers.receive(FIRST, True)["state"] == "same"
    # Same revision, different content: kept until the person says otherwise.
    assert "saved" not in store.layers.receive(OTHER, True)
    assert store.layers.listing()[0]["items"][0]["title"] == "Water table"
    assert store.layers.receive(OTHER, True, True)["saved"]
    assert store.layers.listing()[0]["items"][0]["title"] == "Different"
    assert store.layers.receive(LATER, True)["state"] == "update"
    assert "saved" not in store.layers.receive(FIRST, True, True)
    assert store.layers.receive(FIRST)["state"] == "older"
    # The same ID from another key is another layer.
    store.layers.receive(FILES["same layer ID, other key"], True)
    assert len(store.layers.listing()) == 2


def test_names_only_contacts(store):
    store.layers.receive(FIRST, True)
    assert store.layers.listing()[0]["signer"] is None
    key = Ed25519PrivateKey.from_private_bytes(bytes.fromhex(V["privateKey"]))
    store.contacts.act("confirm", code=sig.card(key, "Ann"), pk=V["key"])
    assert store.layers.listing()[0]["signer"] == "Ann"
    store.contacts.act("revoke", pk=V["key"])
    assert store.layers.listing()[0]["revoked"]


def test_stays_out_of_the_private_map_sync_and_reports(store):
    store.layers.receive(FIRST, True)
    assert store.sync.marks() == []
    assert store.entries() == []
    assert store.layers.mine()["marks"] == []
    pk, layer = V["key"], store.layers.listing()[0]["layer"]
    store.layers.change(pk, layer, "hide")
    assert store.layers.listing()[0]["hidden"]
    # An update stays hidden.
    store.layers.receive(LATER, True)
    assert store.layers.listing()[0]["hidden"]
    store.layers.change(pk, layer, "remove")
    assert store.layers.listing() == []


def test_shares_only_what_was_picked(store):
    secret, route = sketch(store, "Secret"), sketch(store, "Route")
    with pytest.raises(ValueError, match="Unlock"):
        store.layers.make("", "Party", [route])
    store.contacts.act("create", name="My-Callsign", password="a long passphrase")
    raw, layer = store.layers.make("", " Party ", [route])
    pk, content, got = L.open_file(raw)
    assert pk == sig.public(store.contacts.key)
    assert got["name"] == "Party" and got["items"] == [
        dict(kind="line", title="Route", points=[A, B])
    ]
    # The hyphen can't turn up by chance in the file's key or signature.
    for private in (b"Secret", route.encode(), secret.encode(), b"My-Callsign"):
        assert private not in content and private not in raw
    # Nothing changed, so it's the same file again.
    assert store.layers.make(layer, "Party", [route])[0] == raw
    with store.lock, store.db:
        store.db.execute("update private_map set title='New route' where uid=?", (route,))
    again, same = store.layers.make(layer, "Party", [route])
    assert same == layer and L.open_file(again)[2]["revision"] > got["revision"]
    assert store.layers.receive(again)["state"] == "yours"
    other = Store(":memory:")
    other.layers.receive(raw, True)
    assert other.layers.receive(again, True)["state"] == "update"
    # A deleted drawing drops out of the picks.
    with store.lock, store.db:
        store.db.execute("delete from private_map where uid=?", (route,))
    assert store.layers.mine()["layers"][0]["marks"] == []
    for picks in ([], [route]):
        with pytest.raises(ValueError, match="Pick"):
            store.layers.make(layer, "Party", picks)
    store.layers.forget(layer)
    assert store.layers.mine()["layers"] == []


def test_api(tmp_path):
    h = {"X-Decentral": "1"}
    with TestClient(make_app(":memory:"), base_url="http://localhost") as c:
        assert c.post("/api/layers/file", content=b"nope", headers=h).status_code == 400
        assert c.post("/api/layers/file", content=b" " * 2_000_001, headers=h).status_code == 413
        r = c.post("/api/layers/file?confirm=true", content=FIRST, headers=h).json()
        assert r["saved"] and c.get("/api/layers").json()[0]["name"] == "Block party"
        bad = c.post("/api/layers/mine", json=dict(name="x", marks=["1"]), headers=h)
        assert bad.status_code == 400 and "Unlock" in bad.json()["detail"]
