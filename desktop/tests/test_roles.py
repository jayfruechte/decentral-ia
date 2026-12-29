import json
import time
from pathlib import Path
from types import SimpleNamespace

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from fastapi.testclient import TestClient

from station import followups, roles
from station import signing as sig
from station.api import make_app
from station.checks import make as check_frame
from station.radio import Radio
from station.store import Store

V = json.loads(
    (
        Path(__file__).resolve().parents[2]
        / "docs/message-format/member-roles-vectors.json"
    ).read_text(encoding="utf-8")
)
PSK = bytes.fromhex(V["channelKey"])
TAG = bytes.fromhex(V["channel"])
HOME = "41.60000,-93.62500"


def key():
    return Ed25519PrivateKey.generate()


def hexed(k):
    return sig.public(k).hex()


def bind(store, psk=PSK, name="Block"):
    return store.bind(SimpleNamespace(settings=SimpleNamespace(psk=psk, name=name)))


@pytest.fixture
def store():
    s = Store(":memory:")
    assert bind(s)
    return s


def add_contact(store, k, name="Ann"):
    store.contacts.act("confirm", code=sig.card(k, name), pk=hexed(k))


def organizer(store):
    """This station's owner, unlocked and chosen as organizer."""
    store.contacts.act("create", name="Me", password="a long passphrase")
    store.roles.choose(hexed(store.contacts.key))
    return store.contacts.key


def follows(store, name="Ann"):
    """A contact this station chose as organizer."""
    ann = key()
    add_contact(store, ann, name)
    store.roles.choose(hexed(ann))
    return ann


def tell(store, by, about, rights, when=1790000000, tag=TAG):
    store.roles.receive(roles.make(by, sig.public(about), rights, tag, when))


def signed(store, k, text=f"#ROAD {HOME} | Tree down", packet=(7, 9), now=None):
    wire, companion = sig.sign(k, text)
    rid = store.add(wire, "Mesh", f"{packet[0]}/{packet[1]}", now=now)
    store.companion(packet[0], companion)
    return rid, wire


def shown(store, rid):
    return next(r for r in store.entries() if r["id"] == rid)


def member_rights(store, pk):
    found = store.roles.current(store.checks.own())
    return found[2].get(pk, 0) if found else 0


def trusts(store, pk):
    """Adds a contact by key alone; the examples threw the private keys away."""
    with store.db:
        store.db.execute("insert into contacts values(?,'Ann',0)", (pk,))
    store.roles.choose(pk)


@pytest.mark.parametrize("case", V["cases"], ids=lambda x: x["name"])
def test_shared_examples(store, case):
    assert roles.channel_tag(PSK) == TAG
    trusts(store, V["organizer"])
    for frame in case["frames"]:
        store.roles.receive(bytes.fromhex(frame))
    assert member_rights(store, V["member"]) == case["role"]


@pytest.mark.parametrize("case", V["refused"], ids=lambda x: x["name"])
def test_refuses(store, case):
    trusts(store, V["organizer"])
    assert roles.read(bytes.fromhex(case["frame"])) is None
    store.roles.receive(bytes.fromhex(case["frame"]))
    assert not store.db.execute("select count(*) from roles").fetchone()[0]


def test_nobody_is_organizer_until_chosen(store):
    ann, bob = key(), key()
    add_contact(store, ann)
    tell(store, ann, bob, 7)
    rid, _ = signed(store, bob)
    assert "role" not in shown(store, rid)
    store.roles.choose(hexed(ann))
    assert shown(store, rid)["role"] == dict(by="Ann", organizer=False)
    store.roles.choose(None)
    assert "role" not in shown(store, rid)


def test_a_role_only_labels(store):
    ann, bob = follows(store), key()
    rid, _ = signed(store, bob)
    before = shown(store, rid)
    tell(store, ann, bob, 7)
    after = shown(store, rid)
    assert after.pop("role") and after == before


def test_each_role_has_its_own_place(store):
    ann, bob = follows(store), key()
    rid, wire = signed(store, bob)
    ref = sig.SUFFIX.search(wire)[1][:16]
    follow, _ = signed(store, bob, f"Update ROAD @{ref} | One lane open", (7, 10))
    assert followups.parse(shown(store, follow)["body"])
    tell(store, ann, bob, roles.FOLLOW_UPS)
    assert "role" not in shown(store, rid) and shown(store, follow)["role"]
    tell(store, ann, bob, roles.REPORTS, 1790000001)
    assert shown(store, rid)["role"] and "role" not in shown(store, follow)


def test_unsigned_reports_have_no_role(store):
    ann, bob = follows(store), key()
    tell(store, ann, bob, 7)
    signed(store, bob)
    # Same radio, no signature.
    rid = store.add(f"#FIRE {HOME} | Smoke", "Mesh", "7/11")
    assert "role" not in shown(store, rid)


def test_distress_never_shows_a_role(store):
    ann, bob = follows(store), key()
    tell(store, ann, bob, 7)
    rid = store.add("#SOS help", "Mesh", "7/12")
    with store.db:
        store.db.execute("update entries set signer=? where id=?", (hexed(bob), rid))
    assert "role" not in shown(store, rid)


def test_organizer_is_named_on_their_own_reports(store):
    ann = follows(store)
    rid, _ = signed(store, ann)
    assert shown(store, rid)["role"] == dict(by="Ann", organizer=True)


def test_revoking_either_one_ends_it(store):
    ann, bob = follows(store), key()
    add_contact(store, bob, "Bob")
    tell(store, ann, bob, 7)
    rid, _ = signed(store, bob)
    assert "role" in shown(store, rid)
    store.contacts.act("revoke", pk=hexed(bob))
    assert "role" not in shown(store, rid) and not member_rights(store, hexed(bob))
    cat = key()
    tell(store, ann, cat, 7)
    rid, _ = signed(store, cat, packet=(8, 1))
    assert "role" in shown(store, rid)
    store.contacts.act("revoke", pk=hexed(ann))
    assert "role" not in shown(store, rid)
    # A revoked organizer can't add more, or be chosen again.
    tell(store, ann, key(), 7)
    assert store.db.execute("select count(*) from roles").fetchone()[0] == 2
    with pytest.raises(ValueError):
        store.roles.choose(hexed(ann))


def test_checks_name_who_was_chosen(store):
    ann, bob, cat, stranger = follows(store), key(), key(), key()
    add_contact(store, bob, "Bob")
    add_contact(store, cat, "Cat")
    rid, text = signed(store, key())
    for k in (bob, cat, stranger):
        store.checks.receive(check_frame(k, text, "", 1, 1790000000))
    assert shown(store, rid)["checkedBy"] == dict(contacts=["Bob", "Cat"], unknown=1)
    tell(store, ann, bob, roles.CHECKS)
    tell(store, ann, stranger, roles.CHECKS)
    tell(store, ann, cat, roles.REPORTS)
    row = shown(store, rid)
    assert row["checkedBy"]["chosen"] == dict(by="Ann", contacts=["Bob"], unknown=1)
    assert row["status"] == "Pending"


def test_strangers_are_not_stored_and_an_organizer_has_a_limit(store, monkeypatch):
    tell(store, key(), key(), 7)
    assert not store.db.execute("select count(*) from roles").fetchone()[0]
    monkeypatch.setattr(roles, "KEPT", 2)
    ann, bob, cat = follows(store), key(), key()
    tell(store, ann, bob, 7)
    tell(store, ann, cat, 0)
    tell(store, ann, key(), 7)
    assert store.db.execute("select count(*) from roles").fetchone()[0] == 2
    # A full list still takes changes, and never forgets what was taken back.
    tell(store, ann, bob, 0, 1790000001)
    tell(store, ann, cat, 7, 1789999999)
    assert not member_rights(store, hexed(bob)) and not member_rights(store, hexed(cat))


# Giving roles


def test_giving_needs_every_piece(store):
    bob = key()
    with pytest.raises(ValueError, match="Unlock"):
        store.roles.give(hexed(bob), 1)
    with store.db:
        store.contacts.act("create", name="Me", password="a long passphrase")
        add_contact(store, bob, "Bob")
    with pytest.raises(ValueError, match="organizer"):
        store.roles.give(hexed(bob), 1)
    me = hexed(store.contacts.key)
    store.roles.choose(me)
    for member, rights in ((me, 1), (hexed(key()), 1), (hexed(bob), 8), (hexed(bob), -1), (hexed(bob), 0)):
        with pytest.raises(ValueError):
            store.roles.give(member, rights)
    store.roles.give(hexed(bob), 5)
    store.contacts.act("revoke", pk=hexed(bob))
    with pytest.raises(ValueError):
        store.roles.give(hexed(bob), 1)


def test_giving_needs_a_known_channel():
    store = Store(":memory:")
    organizer(store)
    bob = key()
    add_contact(store, bob, "Bob")
    with pytest.raises(ValueError, match="radio"):
        store.roles.give(hexed(bob), 1)
    assert store.roles.info()["channel"] is False


def test_give_change_take_back_and_send_again(store):
    me, bob = organizer(store), key()
    add_contact(store, bob, "Bob")
    sent = []

    def send(frame):
        sent.append(roles.read(frame))
        return "Handed to radio"

    # Taking back one nobody heard sends nothing.
    store.roles.give(hexed(bob), 1)
    store.roles.give(hexed(bob), 0)
    assert not store.roles.dispatch(send)

    store.roles.give(hexed(bob), 5)
    store.roles.give(hexed(bob), 5)
    assert store.roles.dispatch(send) and not store.roles.dispatch(send)
    store.roles.give(hexed(bob), 5)  # again, for whoever missed it
    store.roles.dispatch(send)
    store.roles.give(hexed(bob), 0)
    store.roles.dispatch(send)
    assert [s[0] for s in sent] == [5, 5, 0]
    assert sent[0][1] < sent[1][1] < sent[2][1]
    assert all(s[2:] == (TAG, sig.public(bob), sig.public(me)) for s in sent)
    assert store.roles.info()["members"][0]["state"] == "Handed to radio"


def test_old_ones_wait_for_the_owner(store):
    organizer(store)
    bob = key()
    add_contact(store, bob, "Bob")
    store.roles.give(hexed(bob), 1)
    with store.db:
        store.db.execute("update roles set time=time-1000")
    assert not store.roles.dispatch(lambda f: pytest.fail("sent"))
    assert store.roles.info()["members"][0]["unsure"]


def test_replacing_the_key_cancels_whats_waiting(store):
    me, bob = organizer(store), key()
    add_contact(store, bob, "Bob")
    store.roles.give(hexed(bob), 1)
    store.contacts.act("lock")
    store.contacts.act(
        "replace", name="Me", password="another passphrase", code="REPLACE", pk=hexed(me)
    )
    assert not store.roles.dispatch(lambda f: pytest.fail("sent"))
    assert store.roles.current(store.checks.own()) is None


def test_radio_passes_them_on_and_waits_for_messages(store):
    ann, bob = follows(store), key()
    radio = Radio(store, "tcp:127.0.0.1", 1)
    radio.device = SimpleNamespace(localNode=SimpleNamespace(nodeNum=5))
    packet = {
        "from": 7,
        "to": 0xFFFFFFFF,
        "channel": 1,
        "id": 3,
        "rxTime": int(time.time()),
        "decoded": {
            "portnum": "PRIVATE_APP",
            "payload": roles.make(ann, sig.public(bob), 7, TAG, 1790000000),
        },
    }
    radio.receive(packet | {"channel": 0}, radio.device)
    assert not member_rights(store, hexed(bob))
    radio.receive(packet, radio.device)
    assert member_rights(store, hexed(bob)) == 7


def test_survives_a_restart(tmp_path):
    path = tmp_path / "s.db"
    store = Store(path)
    bind(store)
    organizer(store)
    bob = key()
    add_contact(store, bob, "Bob")
    store.roles.give(hexed(bob), 3)
    with store.db:
        store.db.execute("update roles set state='Sending'")
    again = Store(path).roles.info()
    assert again["channel"] and again["organizer"]
    assert again["members"][0]["state"] == "Uncertain"


def test_api_refuses_without_a_radio():
    with TestClient(make_app(":memory:", demo=True), base_url="http://127.0.0.1") as c:
        head = {"x-decentral": "1"}
        assert c.get("/api/roles").json() == dict(channel=False, organizer=None, members=[])
        assert c.post("/api/roles", json=dict(member="aa", rights=1), headers=head).status_code == 400
        assert c.post("/api/roles/organizer", json=dict(pk="aa"), headers=head).status_code == 400
        assert c.post("/api/roles/organizer", json=dict(pk=None), headers=head).status_code == 200
