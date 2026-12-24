import time
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from station.api import make_app
from station.protocol import parse
from station.radio import Radio
from station.store import Store


def test_local_index():
    assert parse("#FIRE 6th Ave & University Ave")[-2:] == (-93.62576, 41.6008)
    assert parse("#FIRE 6th & University")[-2:] == (-93.62576, 41.6008)
    assert parse("#FIRE HERE")[-2:] == (None, None)
    assert parse("#ROAD 41.60,-93.625 Tree down")[2:] == ("Tree down", -93.625, 41.6)
    assert parse("chat #FIRE")[0] == "CHAT"
    assert parse("#UNKNOWN 41.60,-93.625")[0] == "UNKNOWN"


def test_persistence(tmp_path):
    path = tmp_path / "db"
    s = Store(path)
    i = s.add("#ROAD HERE", packet="a")
    with pytest.raises(ValueError):
        s.update(i, "Verified")
    s.update(i, "Place", -93.62, 41.6)
    s.update(i, "Verified")
    s.update(i, "Declined")
    s.db.close()
    s = Store(path)
    assert not s.add("#ROAD HERE", packet="a")
    assert s.entries()[0]["status"] == "Declined"
    s.update(i, "Pending")
    assert s.entries()[0]["lat"] == 41.6
    assert s.add("#ROAD HERE", packet="b")


def test_queue(tmp_path):
    path = tmp_path / "q"
    s = Store(path)
    s.add("chat", delivery="Queued")
    s.add("#POWER HERE", delivery="Queued")
    i = s.add("stale", delivery="Queued", now=time.time() - 1000)
    s.db.close()
    s = Store(path)
    sent = []
    for _ in range(3):
        s.dispatch(sent.append)
    assert sent == ["#POWER HERE", "chat"]
    assert s.entries()[0]["delivery"] == "Stale"
    s.update(i, "Retry")
    with pytest.raises(IOError):
        s.dispatch(lambda _: (_ for _ in ()).throw(OSError()))
    assert s.entries()[0]["delivery"] == "Uncertain"
    assert not s.dispatch(sent.append)


def test_radio():
    s = Store(":memory:")
    r = Radio(s, None, 1)
    r.device = SimpleNamespace(localNode=SimpleNamespace(nodeNum=1))
    packet = {"id": 5, "from": 8, "to": 0xFFFFFFFF, "decoded": {"text": "#FIRE HERE"}}
    r.receive(packet, r.device)
    assert not s.entries()
    packet["channel"] = 1
    for _ in range(2):
        r.receive(packet, r.device)
    assert len(s.entries()) == 1 and s.entries()[0]["lon"] is None


def test_isolation(tmp_path):
    api = make_app(tmp_path / "test", demo=True)
    with TestClient(api, base_url="http://127.0.0.1") as c:
        url = "/api/messages"
        assert c.get("/api/state").json()["demo"]
        assert c.post(url, json={"text": "hello"}).status_code == 403
        c.headers["x-decentral"] = "1"
        for msg in [
            {"text": "#SOS"},
            {"text": "é" * 83},
            {"text": "x", "transmit": True},
        ]:
            assert c.post(url, json=msg).status_code == 400
        assert c.post(url, json={"text": "#ROAD HERE"}).is_success
        assert c.get("/api/map").json()["type"] == "FeatureCollection"
        assert not (tmp_path / "test").exists()


def test_rotation_blocks_old_queue(tmp_path):
    db = tmp_path / "private"
    s = Store(db)
    channel = SimpleNamespace(settings=SimpleNamespace(name="Drill", psk=b"a" * 32))
    assert s.bind(channel)
    s.db.close()
    s = Store(db)
    assert s.bind(channel)
    channel.settings.psk = b"b" * 32
    assert not s.bind(channel)
