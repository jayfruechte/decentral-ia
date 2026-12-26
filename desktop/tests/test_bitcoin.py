import json
import time
from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from station.api import make_app
from station.bitcoin import KEPT, UNFINISHED, Transaction, address, read_frame, split
from station.radio import Radio
from station.store import Store

vectors = json.loads(
    (
        Path(__file__).resolve().parents[2]
        / "docs/message-format/bitcoin-relay-vectors.json"
    ).read_text(encoding="utf8")
)
V = vectors["transactions"][0]
RAW = bytes.fromhex(V["raw"])
FRAMES = [bytes.fromhex(f) for f in V["frames"]]
HEADERS = {"X-Decentral": "1"}


@pytest.fixture
def relay():
    return Store(":memory:").relay


def made(size, seed=0):
    """A transaction of about this size that has the right shape and means nothing."""
    script = bytes([seed]) * size
    return Transaction(
        b"\1\0\0\0\1" + bytes(36) + b"\1\x51" + bytes(4)
        + b"\1" + bytes(8) + b"\xfd" + size.to_bytes(2, "little") + script + bytes(4)
    )


def test_reads_the_shared_transaction():
    tx = Transaction.from_hex(" " + V["raw"].upper() + "\n")
    facts = tx.facts(V["network"])
    assert tx.txid == V["txid"]
    assert [o["address"] for o in facts["outputs"]] == [
        o["address"] for o in V["outputs"]
    ]
    assert facts["outputs"][0]["amount"] == "1.12340000 BTC"
    assert split(tx, V["network"]) == FRAMES and facts["parts"] == 3


@pytest.mark.parametrize("why", vectors["refuseTransactions"])
def test_refuses_transactions(why):
    with pytest.raises(ValueError):
        Transaction.from_hex(vectors["refuseTransactions"][why])


def test_refuses_what_is_too_big_or_claims_too_much():
    with pytest.raises(ValueError, match="Too big"):
        made(2500)
    with pytest.raises(ValueError):
        Transaction(b"\1\0\0\0\xff" + b"\xff" * 8 + bytes(60))


@pytest.mark.parametrize("why", vectors["refuseFrames"])
def test_refuses_frames(why):
    assert read_frame(bytes.fromhex(vectors["refuseFrames"][why])) is None


def test_addresses():
    # From BIP 173 and BIP 350.
    program = bytes.fromhex("751e76e8199196d454941c45d1b3a323f1433bd6")
    key = bytes.fromhex(
        "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
    )
    assert address(b"\0\x14" + program, 0) == "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
    assert address(b"\0\x14" + program, 1) == "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"
    assert (
        address(b"\x51\x20" + key, 0)
        == "bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0"
    )
    assert address(b"\x6a\1\1", 0) is None


def test_parts_arrive_in_any_order(relay):
    relay.receive(7, FRAMES[2])
    relay.receive(7, FRAMES[0])
    relay.receive(7, FRAMES[0])
    relay.receive(8, FRAMES[1])
    waiting = relay.listing()["arriving"]
    assert {(a["sender"], a["have"], tuple(a["missing"])) for a in waiting} == {
        ("!00000007", 2, (2,)),
        ("!00000008", 1, (1, 3)),
    }
    relay.receive(7, FRAMES[1])
    (r,) = relay.listing()["relays"]
    assert (r["txid"], r["hex"], r["mine"]) == (V["txid"], V["raw"], False)
    for f in FRAMES:
        relay.receive(7, f)
    after = relay.listing()
    assert len(after["relays"]) == 1 and len(after["arriving"]) == 1


def test_discards_what_does_not_add_up(relay):
    for f in vectors["badTransfer"]["frames"]:
        relay.receive(7, bytes.fromhex(f))
    assert relay.listing() == dict(relays=[], arriving=[])
    relay.receive(7, FRAMES[0])
    relay.receive(7, FRAMES[0][:-1] + b"x")
    assert relay.listing()["arriving"] == []


def test_keeps_only_so_much(relay):
    now = time.time()
    relay.receive(1, FRAMES[0], now - 25 * 3600)
    for i in range(UNFINISHED + 5):
        relay.receive(100 + i, FRAMES[0], now + i)
    waiting = relay.listing()["arriving"]
    assert len(waiting) == UNFINISHED
    assert "!00000064" not in {a["sender"] for a in waiting}
    for i in range(KEPT + 3):
        relay.receive(500 + i, split(made(1), 1)[0], now)
    assert relay.counts()["received"] == KEPT


def test_sends_after_everything_else_and_again_on_request():
    s = Store(":memory:")
    rid = s.relay.queue(Transaction(RAW), 0)
    s.relay.queue(Transaction(RAW), 0)
    s.add("hello", "You", delivery="Queued")
    s.add("#INFO NOLOC | Drill", "You", delivery="Queued")
    sent = []

    def send(payload):
        sent.append(payload)
        return "Handed to radio"

    while s.dispatch(send) or s.relay.dispatch(send):
        pass
    assert sent == ["#INFO NOLOC | Drill", "hello", *FRAMES]
    assert s.relay.listing()["relays"][0]["states"] == ["Handed to radio"] * 3
    s.relay.resend(rid, [1])
    assert s.relay.dispatch(send) and not s.relay.dispatch(send)
    assert sent[-1] == FRAMES[1]
    with pytest.raises(ValueError):
        s.relay.resend(rid, [3])


def test_late_answers_and_refusals(relay):
    rid = relay.queue(Transaction(RAW), 0)
    relay.dispatch(lambda f: ("Uncertain", 91))
    relay.dispatch(lambda f: ("Uncertain", 92))
    relay.dispatch(lambda f: "Refused")
    relay.settle(91, 0)
    relay.settle(92, 5)
    states = lambda: relay.listing()["relays"][0]["states"]  # noqa: E731
    assert states() == ["Handed to radio", "Refused", "Refused"]
    # An answer to the first try says nothing about the second.
    relay.resend(rid, [0])
    relay.dispatch(lambda f: ("Uncertain", 93))
    relay.resend(rid, [0])
    relay.settle(93, 0)
    assert states()[0] == "Queued"


def test_nothing_old_goes_out_by_itself(relay):
    rid = relay.queue(Transaction(RAW), 0)
    relay.db.execute("update relay_sends set created=created-1000")
    assert not relay.dispatch(lambda f: pytest.fail("sent"))
    relay.resend(rid)
    relay.cancel(rid)
    assert not relay.dispatch(lambda f: pytest.fail("sent"))
    relay.delete(rid)
    assert relay.listing()["relays"] == []


def test_survives_a_restart(tmp_path):
    path = tmp_path / "s.sqlite"
    s = Store(path)
    s.relay.queue(Transaction(RAW), 0)
    s.relay.receive(7, FRAMES[0])
    with s.db:
        s.db.execute("update relay_sends set state='Sending' where part=0")
    s.db.close()
    again = Store(path).relay.listing()
    assert again["relays"][0]["states"] == ["Uncertain", "Queued", "Queued"]
    assert again["arriving"][0]["missing"] == [2, 3]


def test_radio_hands_over_parts_and_leaves_chat_alone():
    s = Store(":memory:")
    radio = Radio(s, None, 1)
    device = SimpleNamespace(localNode=SimpleNamespace(nodeNum=5))
    radio.device = device
    for i, f in enumerate(FRAMES):
        packet = dict(
            channel=1, to=0xFFFFFFFF, id=i + 1,
            decoded=dict(portnum="PRIVATE_APP", payload=f), **{"from": 9},
        )
        radio.receive(dict(packet, channel=0), device)
        radio.receive(dict(packet, to=5), device)
        radio.receive(dict(packet, **{"from": 5}), device)
        assert s.relay.counts()["received"] == 0
        radio.receive(packet, device)
    assert s.relay.counts()["received"] == 1 and s.entries() == []


def test_api_checks_before_it_queues():
    with TestClient(make_app(":memory:"), base_url="http://127.0.0.1") as c:
        body = dict(hex=V["raw"], network=0)
        assert c.post("/api/bitcoin", json=body).status_code == 403
        facts = c.post("/api/bitcoin", json=body, headers=HEADERS).json()
        assert facts["txid"] == V["txid"] and c.get("/api/bitcoin").json()["relays"] == []
        # No radio, so it can be read but not queued.
        r = c.post("/api/bitcoin", json=dict(body, confirm=facts["txid"]), headers=HEADERS)
        assert r.status_code == 400 and c.get("/api/bitcoin").json()["relays"] == []
        for bad in (dict(body, hex="zz"), dict(body, network=4), dict(body, confirm="x")):
            assert c.post("/api/bitcoin", json=bad, headers=HEADERS).status_code in (400, 422)
        assert c.post("/api/bitcoin/9", json=dict(action="send"), headers=HEADERS).status_code == 400
