import time
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from station.api import make_app
from station.coverage import cell, observation
from station.radio import Radio
from station.store import Store


def receiver(path=":memory:", uri="usb:dummy"):
    station = Store(path)
    radio = Radio(station, uri, 1)
    device = SimpleNamespace(localNode=SimpleNamespace(nodeNum=12), nodesByNum={})
    radio._activate(device)
    return radio, device


def sample():
    return {
        "from": 23,
        "to": 0xFFFFFFFF,
        "channel": 1,
        "rxTime": int(time.time()),
        "rxRssi": -84,
        "rxSnr": -8.5,
        "hopStart": 3,
        "hopLimit": 3,
        "decoded": {"portnum": "NODEINFO_APP"},
    }


def test_local_only_and_persistent_cells(tmp_path):
    path = tmp_path / "radio"
    r, d = receiver(path)
    p = sample()
    r.receive(p, d)
    assert not r.coverage.rows()
    r.coverage.set_mode("fixed", -93.625, 41.59)
    for invalid in (
        {"from": 12},
        {"channel": 0},
        {"to": 12},
        {"viaMqtt": True},
        {"rxTime": 0},
        {"rxTime": p["rxTime"] - 50},
        {"rxRssi": 0},
        {"rxSnr": float("nan")},
        {"rxSnr": 42},
    ):
        r.receive(p | invalid, d)
    assert not r.coverage.rows()
    r.receive(p, d)
    r.receive(p | {"rxSnr": -5.5}, d)
    r.receive(p | {"hopStart": 0}, d)
    r.receive(p | {"hopLimit": 2}, d)
    r.store.db.close()
    r, d = receiver(path)
    assert r.coverage.mode == "off"
    (row,) = r.coverage.rows()
    assert set(row) == {"row", "col", "direct", "relayed", "signal", "day"}
    assert (row["row"], row["col"]) == cell(-93.625, 41.59)
    assert row["direct"] == row["relayed"] == 2 and row["signal"] == -7
    assert len(row["day"]) == 10
    r.coverage.set_mode("clear")
    assert not r.coverage.rows()


def test_radio_fix():
    r, d = receiver(uri="ble:dummy")
    r.coverage.set_mode("gps")
    p = sample()
    fix = {
        "latitudeI": 415900000,
        "longitudeI": -936250000,
        "time": p["rxTime"],
        "precisionBits": 32,
    }
    d.nodesByNum[23] = {"position": fix}
    r.receive(p, d)
    for bad in (
        {"time": p["rxTime"] - 40},
        {"precisionBits": 11},
        {"longitudeI": None},
    ):
        d.nodesByNum[12] = {"position": fix | bad}
        r.receive(p, d)
    assert not r.coverage.rows()
    d.nodesByNum[12] = {"position": fix}
    r.receive(p, d)
    assert r.coverage.rows()[0]["direct"] == 1
    r.coverage.set_mode("off")
    r.receive(p, d)
    assert r.coverage.rows()[0]["direct"] == 1


def test_capped_and_relay_only():
    r, d = receiver()
    r.coverage.set_mode("fixed", -93.62, 41.59)
    p = sample() | {"hopLimit": 1}
    for _ in range(110):
        r.receive(p, d)
    (row,) = r.coverage.rows()
    assert row["relayed"] == 99 and row["signal"] is None and row["direct"] == 0
    assert observation(p | {"rxTime": 0}, time.time(), 20) == (False, -8.5)
    with pytest.raises(ValueError):
        r.coverage.set_mode("fixed", 0, 91)


def test_no_network_or_demo_recording():
    r, _ = receiver(uri="tcp:example")
    with pytest.raises(ValueError):
        r.coverage.set_mode("gps")
    with TestClient(
        make_app(":memory:", demo=True),
        base_url="http://127.0.0.1",
        headers={"x-decentral": "1"},
    ) as c:
        assert len(c.get("/api/coverage").json()) == 24
        assert c.post("/api/coverage", json={"mode": "gps"}).status_code == 400
        assert c.post("/api/coverage", json={"mode": "clear"}).json()["count"] == 0
        assert not c.get("/api/coverage").json()
