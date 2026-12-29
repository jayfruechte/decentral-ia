import base64
import hashlib
import json
import socket
import sqlite3
import struct
import threading
import time
from pathlib import Path

import pytest
from cryptography.hazmat.primitives.asymmetric.x25519 import (
    X25519PrivateKey,
    X25519PublicKey,
)
from fastapi import FastAPI
from fastapi.testclient import TestClient

from station import sync as s
from station.api import make_app
from station.store import Store

VECTORS = Path(__file__).resolve().parents[2] / "docs/message-format/sync-vectors.json"
HEADERS = {"X-Decentral": "1"}
HOME = (-93.625, 41.6)
UID = "0123456789abcdef" * 2


def phone_keys(psk, mode, private, reply, hello):
    transcript = hello + reply[:32]
    shared = private.exchange(X25519PublicKey.from_public_bytes(reply[:32]))
    return s.session(shared, psk, transcript), transcript


class Phone:
    """The iPhone's side of the connection."""

    def __init__(self, address, psk, mode):
        self.conn = socket.create_connection(address, timeout=5)
        private = X25519PrivateKey.generate()
        public = private.public_key().public_bytes_raw()
        hello = s.MAGIC + bytes([mode]) + s.key_id(psk) + public
        self.conn.sendall(hello)
        reply = s.exactly(self.conn, 64)
        (up, down, cd, cp, self.lasting), transcript = phone_keys(
            psk, mode, private, reply, hello
        )
        assert reply[32:] == s.tag(cd, transcript)
        self.confirm = s.tag(cp, transcript)
        self.channel = s.Channel(self.conn, up, down)

    def __enter__(self):
        self.conn.sendall(self.confirm)
        return self

    def __exit__(self, *_):
        self.conn.close()

    def ask(self, **message):
        self.channel.send(message)
        return self.channel.receive()

    def apply(self, state, reviews=(), put=(), delete=()):
        return self.ask(
            type="apply",
            hash=state["hash"],
            reviews=list(reviews),
            put=list(put),
            delete=list(delete),
        )


@pytest.fixture
def store():
    store = Store(":memory:")
    store.sync.start("127.0.0.1")
    yield store
    store.sync.stop()


def address(store):
    return store.sync.listener.getsockname()


def invite(store):
    prefix, host, port, secret = store.sync.invite().split(":")
    assert prefix == "DIS1" and host == "127.0.0.1" and int(port) == address(store)[1]
    return base64.urlsafe_b64decode(secret + "=")


def pair(store):
    with Phone(address(store), invite(store), 0) as phone:
        phone.ask(type="get")
        return phone.lasting


def refused(store, psk, mode):
    with pytest.raises((s.Refused, OSError)):
        with Phone(address(store), psk, mode) as phone:
            phone.ask(type="get")


def until(check):
    for _ in range(100):
        if check():
            return
        time.sleep(0.02)
    raise AssertionError("never happened")


def report(store, text="#ROAD 41.60000,-93.62500 | Tree", packet="7/1", **kw):
    return store.add(text, "Mesh", packet=packet, **kw)


def change(r, **new):
    return {k: r[k] for k in ("id", "text", "verdict", "note", "moved", "keep")} | new


def note(uid=UID, title="Spare key", points=None):
    return dict(
        uid=uid, kind="note", title=title, points=points or [[41_600_000, -93_625_000]]
    )


# Connection


def test_pairs_once_then_uses_the_lasting_key(store):
    secret = invite(store)
    with Phone(address(store), secret, 0) as phone:
        assert phone.ask(type="get")["type"] == "state"
        lasting = phone.lasting
    assert store.sync.info()["paired"] and not store.sync.info()["waiting"]
    refused(store, secret, 0)
    refused(store, secret, 1)
    for _ in range(2):
        with Phone(address(store), lasting, 1) as phone:
            assert phone.ask(type="get")["type"] == "state"
    # Another phone pairing takes the only place.
    pair(store)
    refused(store, lasting, 1)


def test_code_expires_and_stops_after_five_wrong_tries(store, monkeypatch):
    secret = invite(store)
    for _ in range(4):
        refused(store, bytes(32), 0)
    with Phone(address(store), secret, 0) as phone:
        assert phone.ask(type="get")
    secret = invite(store)
    for _ in range(5):
        refused(store, bytes(32), 0)
    refused(store, secret, 0)
    secret = invite(store)
    now = time.monotonic()
    monkeypatch.setattr(s.time, "monotonic", lambda: now + s.CODE_SECONDS + 1)
    assert not store.sync.info()["waiting"]
    refused(store, secret, 0)


def test_wrong_confirmation_pairs_nobody(store):
    phone = Phone(address(store), invite(store), 0)
    phone.confirm = bytes(32)
    with pytest.raises((s.Refused, OSError)), phone:
        phone.ask(type="get")
    until(lambda: "wrong code" in store.sync.problem)
    assert not store.sync.info()["paired"]
    # An old warning goes away once the phone gets in.
    pair(store)
    assert not store.sync.info()["problem"]


def test_nothing_is_said_to_a_stranger(store):
    for sent in (b"GET / HTTP/1.1\r\n\r\n" + bytes(40), s.MAGIC + b"\x02" + bytes(40)):
        with socket.create_connection(address(store), timeout=5) as conn:
            conn.sendall(sent)
            try:
                assert conn.recv(100) == b""
            except ConnectionResetError:
                pass


def test_changed_replayed_and_oversized_frames_end_it(store):
    lasting = pair(store)
    get = json.dumps(dict(type="get")).encode()

    def changed(phone):
        box = bytearray(phone.channel.seal(get))
        box[-1] ^= 1
        return bytes(box)

    def replayed(phone):
        box = phone.channel.seal(get)
        phone.conn.sendall(box)
        assert phone.channel.receive()["type"] == "state"
        return box

    for bad in (
        changed,
        replayed,
        lambda p: struct.pack(">I", s.LARGEST + 1),
        lambda p: struct.pack(">I", 3) + b"abc",
        lambda p: p.channel.seal(b"[]"),
        lambda p: p.channel.seal(b"{"),
        lambda p: p.channel.seal(b'{"type":"apply"}'),
        lambda p: p.channel.seal(b'{"type":"other"}'),
    ):
        with Phone(address(store), lasting, 1) as phone:
            phone.conn.sendall(bad(phone))
            with pytest.raises((s.Refused, OSError)):
                phone.channel.receive()
    with Phone(address(store), lasting, 1) as phone:
        assert phone.ask(type="get")["counter"] == 0


def test_a_silent_visitor_gives_up_the_place(store, monkeypatch):
    lasting = pair(store)
    monkeypatch.setattr(s, "WAIT", 0.3)
    with socket.create_connection(address(store)) as conn:
        conn.sendall(s.MAGIC)
        time.sleep(0.4)
        monkeypatch.setattr(s, "WAIT", 5)
        with Phone(address(store), lasting, 1) as phone:
            assert phone.ask(type="get")


def test_unpair_and_off(store):
    lasting = pair(store)
    with Phone(address(store), lasting, 1) as phone:
        assert phone.ask(type="unpair") == dict(type="unpaired")
    assert not store.sync.info()["paired"]
    refused(store, lasting, 1)
    where = address(store)
    store.sync.stop()
    assert not store.sync.info()["on"]
    until(lambda: _closed(where))
    with pytest.raises(ValueError, match="Turn on"):
        store.sync.invite()
    for host in ("0.0.0.0", "8.8.8.8", "100.64.0.1", "169.254.1.1"):
        with pytest.raises(ValueError, match="Wi-Fi"):
            store.sync.start(host)


def _closed(where):
    try:
        socket.create_connection(where, timeout=1).close()
    except OSError:
        return True


# What is said and applied


def test_state_leaves_out_what_does_not_belong(store):
    text = "#ROAD 41.60000,-93.62500 | Tree"
    rid = report(store, text, packet="7/1")
    store.add(text, "Local")
    report(store, "#SOS", packet="7/2")
    report(store, "hello", packet="7/3")
    report(store, "#ROAD bad \ufffd", packet="7/4", damaged=b"#ROAD bad \xff")
    state = store.sync.state()
    assert [r["id"] for r in state["reports"]] == [rid]
    assert state["reports"][0] == dict(
        id=rid,
        keys=["7/1"],
        text=hashlib.sha256(text.encode()).hexdigest(),
        verdict=None,
        note="",
        moved=None,
        keep=None,
    )
    assert "hello" not in json.dumps(state)


def test_reviews_apply_and_come_back_the_same(store):
    rid = report(store)
    state = store.sync.state()
    keep = int(time.time()) + 3600
    new = change(
        state["reports"][0],
        verdict="verified",
        note="Saw it",
        moved=[41_610_000, -93_630_000],
        keep=keep,
    )
    reply = store.sync.apply(
        dict(hash=state["hash"], reviews=[new], put=[], delete=[])
    )
    assert reply == dict(type="applied", counter=1, skipped=[])
    e = store.entries()[0]
    assert (e["status"], e["review"], e["lat"], e["lon"], e["keep_until"]) == (
        "Verified",
        "Saw it",
        41.61,
        -93.63,
        keep,
    )
    again = store.sync.state()["reports"][0]
    assert change(again) == new
    # Putting the pin back restores what was received.
    state = store.sync.state()
    back = change(again, moved=None, keep=0, verdict="declined", note="")
    store.sync.apply(dict(hash=state["hash"], reviews=[back], put=[], delete=[]))
    e = store.entries()[0]
    assert (e["id"], e["lat"], e["lon"], e["moved"]) == (rid, 41.6, -93.625, 0)
    assert (e["status"], e["keep_until"], e["note"]) == ("Declined", 0, "")


def test_items_it_cannot_hold_are_named_and_left_alone(store):
    placed = report(store)
    unplaced = report(store, "#POWER NOLOC | Out", packet="7/2")
    state = store.sync.state()
    a, b = state["reports"]
    for bad in (
        change(a, moved=[100_000_000, 10_000_000]),
        change(b, verdict="verified"),
        change(a, note="n" * 201, verdict="accepted"),
        change(a, text="0" * 64),
        change(a, verdict="maybe"),
        change(a, verdict=["accepted"]),
        change(a, keep=-1),
        change(a, keep=True),
        change(a, moved=[1.5, 2]),
        change(a, id=999),
    ):
        state = store.sync.state()
        reply = store.sync.apply(
            dict(hash=state["hash"], reviews=[bad], put=[], delete=[])
        )
        assert reply["skipped"] == [bad["id"]], bad
    marks = [
        note("a" * 32, "x" * 501),
        note("b" * 32, " "),
        note("c" * 32, points=[[91_000_000, 0]]),
        dict(uid="d" * 32, kind="line", title="x" * 101, points=[[0, 0], [1, 1]]),
        dict(uid="e" * 32, kind="line", title="Same", points=[[0, 0], [0, 0]]),
        dict(uid="f" * 32, kind="line", title="Long", points=[[0, i] for i in range(501)]),
        dict(uid="1" * 32, kind="circle", title="x", points=[[0, 0]]),
    ]
    state = store.sync.state()
    reply = store.sync.apply(dict(hash=state["hash"], reviews=[], put=marks, delete=[]))
    assert reply["skipped"] == [m["uid"] for m in marks]
    assert store.sync.state()["marks"] == []
    assert {e["status"] for e in store.entries()} == {"Pending"} and placed != unplaced


def test_all_or_nothing(store):
    report(store)
    state = store.sync.state()
    with pytest.raises(s.Refused):
        store.sync.apply(
            dict(
                hash=state["hash"],
                reviews=[change(state["reports"][0], verdict="declined")],
                put=[note()],
                delete=["not a uid"],
            )
        )
    assert store.sync.state() == state
    assert store.entries()[0]["status"] == "Pending"


def test_stale_when_changed_since(store):
    report(store)
    state = store.sync.state()
    # A new report from the radio is no reason to start over.
    report(store, "#FIRE 41.60000,-93.62500 | Smoke", packet="7/9")
    assert store.sync.state()["hash"] == state["hash"]
    store.update(1, "Accepted")
    changes = dict(hash=state["hash"], reviews=[], put=[note()], delete=[])
    assert store.sync.apply(changes) == dict(type="stale")
    assert store.sync.state()["marks"] == [] and store.sync.state()["counter"] == 0
    # The same list can't be applied twice, either.
    changes["hash"] = store.sync.state()["hash"]
    assert store.sync.apply(changes)["counter"] == 1
    assert store.sync.apply(changes) == dict(type="stale")


def test_marks_put_changed_and_deleted_over_the_connection(store):
    lasting = pair(store)
    line = dict(
        uid="b" * 32,
        kind="line",
        title="Café path",
        points=[[41_600_001, -93_625_001], [41_610_000, -93_620_000]],
    )
    with Phone(address(store), lasting, 1) as phone:
        assert phone.apply(phone.ask(type="get"), put=[note(), line])["counter"] == 1
        state = phone.ask(type="get")
        assert state["marks"] == [note(), line]
        phone.apply(state, put=[note(title="Moved")], delete=[line["uid"]])
        assert phone.ask(type="get")["marks"] == [note(title="Moved")]
    assert store.sync.info()["synced"]


def test_an_older_database_gains_ids_and_keeps_its_store(tmp_path):
    path = tmp_path / "old.sqlite"
    db = sqlite3.connect(path)
    db.execute(
        "create table private_map(id integer primary key autoincrement, kind text not null, title text not null, points text not null)"
    )
    db.execute(
        "insert into private_map(kind,title,points) values('note','Old','[[-93.625,41.6]]')"
    )
    db.commit()
    db.close()
    first = Store(path).sync.state()
    assert first["marks"][0]["title"] == "Old" and len(first["marks"][0]["uid"]) == 32
    assert Store(path).sync.state() == first
    assert Store(tmp_path / "new.sqlite").sync.state()["store"] != first["store"]


def test_whole_millionths():
    assert [s.micro(x) for x in (41.6, -93.625, 0.0000005, -0.0000005)] == [
        41_600_000,
        -93_625_000,
        1,
        0,
    ]


def test_api_stays_on_loopback_and_out_of_the_demo(monkeypatch):
    monkeypatch.setattr("station.api.own_address", lambda: "127.0.0.1")
    app = make_app(":memory:")
    with TestClient(app, base_url="http://127.0.0.1") as client:

        def post(action):
            return client.post("/api/sync", json=dict(action=action), headers=HEADERS)

        assert client.get("/api/sync").json()["on"] is False
        assert post("invite").status_code == 400
        # Without a network there's no address a phone could reach.
        assert "Wi-Fi" in post("on").json()["detail"]
        monkeypatch.setattr(s, "usable", lambda host: host)
        assert post("on").json()["on"]
        code = post("invite").json()
        assert code["code"].startswith("DIS1:127.0.0.1:") and code["image"]
        # The sync port isn't the dashboard.
        port = int(code["code"].split(":")[2])
        with socket.create_connection(("127.0.0.1", port), timeout=5) as conn:
            conn.sendall(b"GET /api/state HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n" + bytes(9))
            try:
                assert conn.recv(100) == b""
            except ConnectionResetError:
                pass
        assert post("off").json()["on"] is False
    with TestClient(make_app(":memory:", demo=True), base_url="http://127.0.0.1") as c:
        refusal = c.post("/api/sync", json=dict(action="on"), headers=HEADERS)
        assert refusal.status_code == 400


def test_a_new_code_has_the_address_wifi_gives_now(store, monkeypatch):
    app = FastAPI()
    where = ["10.0.0.5"]
    s.register(app, store.sync, False, lambda: where[0])
    begin = store.sync.start

    def start(host):
        begin("127.0.0.1")
        store.sync.host = host

    monkeypatch.setattr(store.sync, "start", start)
    with TestClient(app) as client:

        def post(action):
            return client.post("/api/sync", json=dict(action=action)).json()

        assert post("on")["address"] == "10.0.0.5"
        listener = store.sync.listener
        assert post("invite")["code"].startswith("DIS1:10.0.0.5:")
        assert store.sync.listener is listener
        where[0] = "192.168.7.7"
        assert post("invite")["code"].startswith("DIS1:192.168.7.7:")
        where[0] = "127.0.0.1"
        assert "Wi-Fi" in post("invite")["detail"]


def test_pairing_outlasts_a_restart_and_keeps_its_port(tmp_path, monkeypatch):
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        monkeypatch.setattr(s, "PORT", free.getsockname()[1])
    first = Store(tmp_path / "a.sqlite")
    first.sync.start("127.0.0.1")
    lasting = pair(first)
    refused(first, bytes(32), 1)  # the desktop hangs up first, which holds the port a while
    where, state = address(first), first.sync.state()
    first.sync.stop()
    first.db.close()
    again = Store(tmp_path / "a.sqlite")
    assert again.sync.info()["paired"] and not again.sync.info()["on"]
    until(lambda: _closed(where))
    again.sync.start("127.0.0.1")
    assert address(again) == where and not again.sync.info()["moved"]
    with Phone(where, lasting, 1) as phone:
        assert phone.ask(type="get") == state
    again.sync.stop()


def test_a_moved_pin_leaves_a_hidden_note(store):
    rid = report(store)
    store.update(rid, "Verified", note="Saw it")
    store.update(rid, "Declined")
    state = store.sync.state()
    assert state["reports"][0]["note"] == ""
    new = change(state["reports"][0], moved=[41_610_000, -93_630_000])
    store.sync.apply(dict(hash=state["hash"], reviews=[new], put=[], delete=[]))
    e = store.entries()[0]
    assert (e["review"], e["status"], e["lat"]) == ("Saw it", "Declined", 41.61)


# Shared examples


def build_vectors():
    out = {}
    for name, mode, psk in (("pairing", 0, bytes(range(32))), ("paired", 1, b"\x11" * 32)):
        p, d = X25519PrivateKey.from_private_bytes(b"\x22" * 32), b"\x33" * 32
        hello = s.MAGIC + bytes([mode]) + s.key_id(psk) + p.public_key().public_bytes_raw()
        d = X25519PrivateKey.from_private_bytes(d)
        transcript = hello + d.public_key().public_bytes_raw()
        up, down, cd, cp, lasting = s.session(p.exchange(d.public_key()), psk, transcript)
        phone, desktop = s.Channel(None, up, down), s.Channel(None, down, up)
        out[name] = dict(
            psk=psk.hex(),
            phonePrivate=("22" * 32),
            desktopPrivate=("33" * 32),
            hello=hello.hex(),
            reply=(transcript[49:] + s.tag(cd, transcript)).hex(),
            confirm=s.tag(cp, transcript).hex(),
            lasting=lasting.hex(),
            phoneFrames=[phone.seal(b'{"type":"get"}').hex() for _ in range(2)],
            desktopFrames=[desktop.seal(b'{"type":"stale"}').hex() for _ in range(2)],
        )
    text = "#ROAD 41.60000,-93.62500 | Café [D1:00000000000000000000000000000000]"
    return dict(
        code=dict(
            text="DIS1:192.168.1.20:4404:"
            + base64.urlsafe_b64encode(bytes(range(32))).rstrip(b"=").decode(),
            host="192.168.1.20",
            port=4404,
            secret=bytes(range(32)).hex(),
        ),
        connections=out,
        text=dict(body=text, sha256=hashlib.sha256(text.encode()).hexdigest()),
        coordinates=[
            dict(degrees=x, millionths=s.micro(x))
            for x in (41.6, -93.625, 41.600005, -93.6250015, 0.0000005, -0.0000005)
        ],
    )


def test_shared_examples():
    assert json.loads(VECTORS.read_text(encoding="utf8")) == build_vectors()
