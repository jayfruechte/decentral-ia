import json
from pathlib import Path

import pytest
from station import signing as sig
from station.store import Store

TEXT = "#FIRE 41.60080,-93.62576 | Café drill"
SECRET = "temporary drill phrase"


@pytest.mark.parametrize("early", [True, False])
def test_sign_and_verify(tmp_path, early):
    key, _ = sig.create("Demo", SECRET)
    text, frame = sig.sign(key, TEXT)
    assert len(frame) == 152 and len(text.encode()) == len(TEXT.encode()) + 38
    path = tmp_path / "local"
    s = Store(path)
    if early:
        s.companion(9, frame)
        assert not s.entries()
        s.db.close()
        s = Store(path)
    rid = s.add(text, "Mesh", "9/1", radio_signed=True)
    s.update(rid, "Declined")
    if not early:
        assert s.entries()[0]["source"] == "Radio-signed"
    s.companion(9, frame)
    s.companion(9, frame)
    s.add(text, "Mesh", "9/2")
    (report,) = s.entries()
    assert report["status"] == "Declined" and report["source"] == "App-signed"
    assert (
        report["detail"] == "Café drill" and report["signer"] == sig.public(key).hex()
    )
    code = sig.card(key, "Demo")
    pk = s.contacts.act("preview", code=code)["pk"]
    assert not s.entries()[0]["callsign"]
    s.contacts.act("confirm", code=code, pk=pk)
    assert s.entries()[0]["callsign"] == "Demo"
    s.contacts.act("revoke", pk=pk)
    assert s.entries()[0]["revoked"]
    with pytest.raises(ValueError):
        s.contacts.act("confirm", code=code, pk=pk)


def test_mismatch():
    key, _ = sig.create("Demo", SECRET)
    text, frame = sig.sign(key, TEXT)
    s = Store(":memory:")
    s.add(text, "Mesh", "3/1")
    s.add(text.replace("Café", "Cafe"), "Mesh", "4/2")
    s.companion(4, frame)
    for bad in (None, b"", frame[:-1], frame[:-1] + bytes([frame[-1] ^ 1])):
        s.companion(3, bad)
    assert all(r["source"] == "Unsigned" for r in s.entries())
    code = sig.card(key, "Demo")
    with pytest.raises(ValueError):
        sig.read_card(code[:8] + ("a" if code[8] != "a" else "b") + code[9:])


def test_queue_restart(tmp_path):
    path = tmp_path / "db"
    s = Store(path)
    info = s.contacts.act("create", "Demo", SECRET)
    assert info["image"].startswith("data:image/png;base64,")
    s.add("#POWER NOLOC | Drill", signed=True, delivery="Queued")
    sent = []
    s.dispatch(lambda payload: sent.append(payload) or "Handed to radio")
    s.db.close()
    s = Store(path)
    with pytest.raises(ValueError):
        s.add(TEXT, signed=True)
    with pytest.raises(ValueError):
        s.contacts.act("unlock", password="wrong")
    s.add("chat", delivery="Queued")
    s.dispatch(lambda payload: sent.append(payload) or "Handed to radio")
    s.dispatch(lambda payload: sent.append(payload) or "Handed to radio")
    assert sig.matches(sent[0], sig.verify(sent[1])) and sent[2] == "chat"
    assert s.contacts.act("unlock", password=SECRET)["pk"] == info["pk"]


def test_limit():
    key, _ = sig.create("Demo", SECRET)
    text = "#INFO NOLOC | " + "x" * 113
    assert len(sig.sign(key, text)[0].encode()) == 165
    for invalid in (
        text + "x",
        text + "é",
        "#FIRE HERE",
        "#SOS NOLOC",
        "#FIRE NOLOC | 41.60,-93.60",
    ):
        with pytest.raises(ValueError):
            sig.sign(key, invalid)


@pytest.mark.parametrize(
    "text",
    [
        "#FIRE 6th Ave & University Ave garage on fire",
        "#FIRE garage on fire at 6th Ave & University Ave",
    ],
)
def test_claude_notes(text):
    from station.protocol import interpret

    r = interpret(text)
    assert (r.lat, r.lon, r.detail) == (41.6008, -93.62576, "garage on fire")


FORMAT = Path(__file__).resolve().parents[2] / "docs/message-format"


@pytest.mark.parametrize("file", ["dia1-vectors.json", "dia1-vectors-swift.json"])
def test_published_vectors(file):
    """One set was made here in Python, the other by the iPhone's Swift code."""
    vectors = json.loads((FORMAT / file).read_text(encoding="utf-8"))
    pk, _ = sig.read_card(vectors["contact"])
    assert pk.hex() == vectors["public_key"]
    for report in vectors["reports"]:
        checked = sig.verify(bytes.fromhex(report["companion"]))
        assert checked[1:3] == (pk, report["observed"])
        assert sig.matches(report["text"], checked)
        assert not sig.matches(report["text"] + "!", checked)


def test_only_known_signers_are_trusted(tmp_path):
    store = Store(tmp_path / "trust.db")
    with store.lock, store.db:
        store.contacts.act("create", name="Me", password="correct horse battery")
    mine = store.add("#INFO NOLOC | mine", signed=True)
    other = sig.create("Them", "another long passphrase")[0]
    text, frame = sig.sign(other, "#INFO NOLOC | theirs", 1_800_000_000)
    theirs = store.add(text, "Mesh", "7/1")
    store.companion(7, frame)
    plain = store.add("#INFO NOLOC | unsigned")
    trusted = lambda: {e["id"]: e["trusted"] for e in store.entries()}
    assert trusted() == {mine: True, theirs: False, plain: False}
    pk = sig.public(other).hex()
    with store.lock, store.db:
        store.contacts.act("confirm", code=sig.card(other, "Them"), pk=pk)
    assert trusted()[theirs]
    with store.lock, store.db:
        store.contacts.act("revoke", pk=pk)
    assert not trusted()[theirs]


def test_review_note_and_original_location(tmp_path):
    store = Store(tmp_path / "review.db")
    rid = store.add("#ROAD 41.60000,-93.60000 | closed")
    entry = lambda: store.entries()[0]
    store.update(rid, "Place", -93.61, 41.61)
    store.update(rid, "Place", -93.62, 41.62)
    assert (entry()["lat"], entry()["moved"]) == (41.62, 1)
    store.update(rid, "Unplace")
    assert (entry()["lat"], entry()["lon"], entry()["moved"]) == (41.6, -93.6, 0)
    store.update(rid, "Verified", note=" seen it ")
    assert entry()["review"] == "seen it"
    store.update(rid, "Pending")
    assert entry()["review"] == ""
    lost = store.add("#INFO NOLOC | somewhere")
    store.update(lost, "Place", -93.6, 41.6)
    store.update(lost, "Verified")
    store.update(lost, "Unplace")
    assert (store.entries()[0]["lat"], store.entries()[0]["status"]) == (
        None,
        "Pending",
    )


def test_lost_key_replacement(tmp_path):
    path = tmp_path / "lost"
    s = Store(path)
    with s.db:
        old = s.contacts.act("create", "Demo", SECRET)
    s.add(TEXT, signed=True, delivery="Queued")
    s.contacts.act("lock")
    args = dict(action="replace", pk=old["pk"], name="Demo", password=SECRET + "-new")
    with pytest.raises(ValueError):
        s.contacts.act(**args)
    with s.db:
        new = s.contacts.act(**args, code="REPLACE")
    assert new["pk"] != old["pk"]
    s.db.close()
    s = Store(path)
    (row,) = s.entries()
    assert row["delivery"] == "Canceled" and row["revoked"] and not row["trusted"]
    with pytest.raises(ValueError):
        s.contacts.act("confirm", code=old["code"], pk=old["pk"])
    s.contacts.act("unlock", password=SECRET + "-new")
    s.add(TEXT, signed=True)
    assert s.entries()[0]["signer"] == new["pk"]
