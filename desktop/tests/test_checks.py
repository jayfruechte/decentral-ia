import json
import time
from pathlib import Path
from types import SimpleNamespace

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from fastapi.testclient import TestClient

from station import checks as c
from station import signing as sig
from station.api import make_app
from station.radio import Radio
from station.store import Store

V = json.loads(
    (
        Path(__file__).resolve().parents[2]
        / "docs/message-format/shared-checks-vectors.json"
    ).read_text(encoding="utf-8")
)
HOME = "41.60000,-93.62500"
TEXT = f"#ROAD {HOME} | Tree down"


@pytest.fixture
def store():
    return Store(":memory:")


def shown(store, rid):
    return next(r for r in store.entries() if r["id"] == rid)


def unlocked(store):
    store.contacts.act("create", name="Me", password="a long passphrase")
    return store.contacts.key


def heard(store, text=TEXT, packet="7/9"):
    return store.add(text, "Mesh", packet)


def verified(store, **kw):
    rid = heard(store, **kw)
    store.update(rid, "Verified")
    return rid


def key():
    return Ed25519PrivateKey.generate()


def add_contact(store, k, name="Ann"):
    store.contacts.act("confirm", code=sig.card(k, name), pk=sig.public(k).hex())


@pytest.mark.parametrize("early", [False, True])
@pytest.mark.parametrize("case", V["cases"], ids=lambda x: x["name"])
def test_shared_examples(store, case, early):
    report = V["reports"][case["report"]]

    def arrive():
        if "companion" in report:
            store.companion(report["radio"], bytes.fromhex(report["companion"]))
        return heard(store, report["text"], f"{report['radio']}/{report['packet']}")

    rid = None if early else arrive()
    for frame in case["frames"]:
        store.checks.receive(bytes.fromhex(frame))
    row = shown(store, rid or arrive())
    assert ("checkedBy" in row) == case["checked"]
    assert row["status"] == "Pending" and "sources" not in row


@pytest.mark.parametrize("case", V["refused"], ids=lambda x: x["name"])
def test_refuses(store, case):
    assert c.read(bytes.fromhex(case["frame"])) is None
    store.checks.receive(bytes.fromhex(case["frame"]))
    assert not store.db.execute("select count(*) from checks").fetchone()[0]


def test_names_contacts_and_counts_others(store):
    ann, stranger, gone = key(), key(), key()
    rid = heard(store)
    for k in (ann, stranger, gone):
        store.checks.receive(c.make(k, TEXT, "7/9", 1, 100))
    add_contact(store, ann)
    add_contact(store, gone, "Gone")
    store.contacts.act("revoke", pk=sig.public(gone).hex())
    assert shown(store, rid)["checkedBy"] == dict(contacts=["Ann"], unknown=1)


def test_a_signed_report_sent_again_keeps_its_check(store):
    text, _ = sig.sign(key(), TEXT)
    rid = heard(store, text)
    store.checks.receive(c.make(key(), text, None, 1, 100))
    heard(store, text, "7/10")
    assert shown(store, rid)["checkedBy"]["unknown"] == 1


def test_never_about_distress_alerts_or_chat(store):
    unlocked(store)
    alert = "#WEATHER NOLOC | Tornado Warning until 8:00 PM: Polk [SAME TOR 1520015+0045 KDMX-NWS 019153]"
    for i, text in enumerate(["#SOS 41.6,-93.6 | help", alert, "hello"]):
        rid = heard(store, text, f"7/{i + 1}")
        store.checks.receive(c.make(key(), text, f"7/{i + 1}", 1, 100))
        assert "checkedBy" not in shown(store, rid)
        with pytest.raises(ValueError):
            store.checks.share(rid, True)


def test_strangers_cannot_push_out_contacts(store, monkeypatch):
    monkeypatch.setattr(c, "KEPT", 5)
    ann = key()
    add_contact(store, ann)
    rid = heard(store)
    store.checks.receive(c.make(ann, TEXT, "7/9", 1, 100), 1)
    for i in range(20):
        store.checks.receive(c.make(key(), TEXT, "7/9", 1, 100), 10 + i)
    assert shown(store, rid)["checkedBy"] == dict(contacts=["Ann"], unknown=4)


# Sending


def test_verifying_sends_nothing(store):
    unlocked(store)
    rid = verified(store)
    assert not store.checks.dispatch(lambda f: pytest.fail("sent"))
    assert shown(store, rid)["shareable"] and "shared" not in shown(store, rid)


def test_shares_and_takes_back(store):
    k = unlocked(store)
    rid = verified(store)
    store.checks.share(rid, True)
    store.checks.share(rid, True)  # a second tap
    sent = []
    send = lambda f: sent.append(f) or "Handed to radio"  # noqa: E731
    assert store.checks.dispatch(send) and not store.checks.dispatch(send)
    assert shown(store, rid)["shared"] == dict(checked=True, state="Handed to radio")
    # Undoing the review doesn't send anything by itself.
    store.update(rid, "Pending")
    assert not store.checks.dispatch(send)
    store.checks.share(rid, False)
    assert store.checks.dispatch(send)
    first, second = map(c.read, sent)
    assert (first[0], second[0]) == (1, 0) and second[1] > first[1]
    assert first[-1] == sig.public(k)
    assert shown(store, rid)["shared"]["checked"] is False
    with pytest.raises(ValueError, match="verified first"):
        store.checks.share(rid, True)

    other = Store(":memory:")
    there = heard(other)
    other.checks.receive(sent[0])
    assert shown(other, there)["checkedBy"]["unknown"] == 1
    other.checks.receive(sent[1])
    other.checks.receive(sent[0])
    assert "checkedBy" not in shown(other, there)


def test_taking_back_what_never_left_sends_nothing(store):
    unlocked(store)
    rid = verified(store)
    store.checks.share(rid, True)
    store.checks.share(rid, False)
    assert "shared" not in shown(store, rid)
    assert not store.checks.dispatch(lambda f: pytest.fail("sent"))


def test_not_for_your_own_reports(store):
    unlocked(store)
    typed = store.add(TEXT, "You", "5/1")
    store.update(typed, "Verified")
    text, frame = sig.sign(store.contacts.key, TEXT)
    store.companion(8, frame)
    signed = verified(store, text=text, packet="8/1")
    for rid in (typed, signed):
        assert "shareable" not in shown(store, rid)
        with pytest.raises(ValueError, match="own report"):
            store.checks.share(rid, True)


def test_needs_an_unlocked_key(store):
    rid = verified(store)
    with pytest.raises(ValueError, match="Unlock"):
        store.checks.share(rid, True)


def test_a_clock_set_back_still_takes_it_back(store, monkeypatch):
    unlocked(store)
    rid = verified(store)
    store.checks.share(rid, True)
    sent = []
    store.checks.dispatch(lambda f: sent.append(f) or "Simulated")
    monkeypatch.setattr(c, "time", SimpleNamespace(time=lambda: 1_700_000_000.0))
    store.checks.share(rid, False)
    store.checks.dispatch(lambda f: sent.append(f) or "Simulated")
    assert c.read(sent[1])[1] == c.read(sent[0])[1] + 1


def test_old_ones_wait_for_a_person(store):
    unlocked(store)
    rid = verified(store)
    store.checks.share(rid, True)
    store.db.execute("update checks set time=time-1000")
    assert not store.checks.dispatch(lambda f: pytest.fail("sent"))
    assert shown(store, rid)["shared"]["state"] == "Stale"
    store.checks.share(rid, True)
    assert store.checks.dispatch(lambda f: "Simulated")


def test_a_replaced_key_sends_nothing_more(store):
    unlocked(store)
    rid = verified(store)
    store.checks.share(rid, True)
    pk = store.contacts.info()["pk"]
    store.contacts.act("lock")
    store.contacts.act(
        "replace", name="New", password="another passphrase", code="REPLACE", pk=pk
    )
    assert not store.checks.dispatch(lambda f: pytest.fail("sent"))
    assert "shared" not in shown(store, rid)


def test_late_answers_from_the_radio(store):
    unlocked(store)
    rid = verified(store)
    store.checks.share(rid, True)
    store.checks.dispatch(lambda f: ("Uncertain", 42))
    assert shown(store, rid)["shared"]["state"] == "Uncertain"
    store.checks.settle(42, 0)
    assert shown(store, rid)["shared"]["state"] == "Handed to radio"


def test_restarting_mid_send_is_uncertain(tmp_path):
    path = tmp_path / "s.db"
    store = Store(path)
    unlocked(store)
    rid = verified(store)
    store.checks.share(rid, True)
    store.db.execute("update checks set state='Sending'")
    store.db.commit()
    store.db.close()
    assert shown(Store(path), rid)["shared"]["state"] == "Uncertain"


def test_heard_by_radio_and_ignored_by_the_other_readers(store):
    radio = Radio(store, None, 1)
    device = SimpleNamespace(localNode=SimpleNamespace(nodeNum=5))
    radio.device = device
    rid = heard(store)
    frame = c.make(key(), TEXT, "7/9", 1, int(time.time()))
    packet = dict(
        channel=1,
        to=0xFFFFFFFF,
        id=3,
        decoded=dict(portnum="PRIVATE_APP", payload=frame),
    )
    radio.receive({**packet, "from": 8, "channel": 0}, device)
    assert "checkedBy" not in shown(store, rid)
    radio.receive({**packet, "from": 8}, device)
    assert shown(store, rid)["checkedBy"]["unknown"] == 1
    assert not store.db.execute("select count(*) from proofs").fetchone()[0]
    assert store.relay.listing() == dict(relays=[], arriving=[])


def test_messages_go_first(store):
    unlocked(store)
    rid = verified(store)
    store.checks.share(rid, True)
    store.add("hello", "You", delivery="Queued")
    order = []
    send = lambda x: order.append(type(x)) or "Simulated"  # noqa: E731
    while store.dispatch(send) or store.checks.dispatch(send):
        pass
    assert order == [str, bytes]


def test_needs_a_radio_and_the_dashboard():
    with TestClient(make_app(":memory:"), base_url="http://127.0.0.1") as client:
        assert client.post("/api/entries/1/check", json=dict(checked=True)).status_code == 403
        r = client.post(
            "/api/entries/1/check",
            json=dict(checked=True),
            headers={"X-Decentral": "1"},
        )
        assert r.status_code == 400 and r.json()["detail"] == "No radio configured"
