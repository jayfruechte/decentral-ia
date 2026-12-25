import json
import os
import time
from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient
from meshtastic.protobuf import mesh_pb2

from station.api import make_app
from station.protocol import distance, interpret
from station.radio import Radio
from station.store import Store

shared = Path(__file__).resolve().parents[2] / "docs/message-format/examples.json"
fixture = Path(
    os.environ.get(
        "DIA_EXAMPLES",
        shared
        if shared.is_file()
        else Path(__file__).parent / "message-format/examples.json",
    )
)
examples = json.loads(fixture.read_text(encoding="utf-8"))


@pytest.mark.parametrize("case", examples, ids=[s["text"] for s in examples])
def test_iphone_examples(case):
    item = interpret(case["text"])
    assert ("chat" if item.kind == "CHAT" else "report") == case["kind"]
    if "tag" in case:
        assert item.kind == case["tag"]
    if "details" in case:
        assert item.detail == case["details"]
    if "place" in case:
        assert distance((item.lon, item.lat), case["place"][::-1]) < 50
    else:
        assert item.lat is item.lon is None


@pytest.mark.parametrize("sep", ["/", "at", "@", "+", "and", "&"])
def test_corners(sep):
    item = interpret(f"#fire: smoke near Sixth Ave {sep} University Ave | drill")
    assert item.detail == "smoke drill"
    assert (item.lon, item.lat) == (-93.62576, 41.6008)
    assert "10 km" in interpret("#FIRE 6th & University").note


def test_compose():
    with TestClient(
        make_app(":memory:"), base_url="http://localhost", headers={"x-decentral": "1"}
    ) as c:

        def point(text):
            return c.post("/api/resolve", json={"text": text}).json()["point"]

        assert point("6th Avenue & University") == "41.60080,-93.62576"
        assert point("HERE") is None and point("University Ave") is None
        assert point("91.000,-193.625") is None


def test_signature_and_position():
    s = Store(":memory:")
    r = Radio(s, None, 1)
    r.device = SimpleNamespace(localNode=SimpleNamespace(nodeNum=1))
    now = int(time.time())

    def receive(n, d, raw=None, channel=1):
        r.receive(
            {
                "from": 5,
                "to": 0xFFFFFFFF,
                "id": n,
                "channel": channel,
                "decoded": d,
                "raw": raw,
            },
            r.device,
        )

    def position(age, bits, channel=1):
        receive(
            10,
            dict(
                portnum="POSITION_APP",
                position=dict(
                    latitudeI=416000000,
                    longitudeI=-936250000,
                    precisionBits=bits,
                    time=now - age,
                ),
            ),
            channel=channel,
        )

    receive(1, dict(text="#FIRE HERE", emoji=1))
    assert not s.entries()
    receive(
        2,
        dict(text="#FIRE HERE"),
        mesh_pb2.MeshPacket.FromString(bytes.fromhex("b00101")),
    )
    assert s.entries()[0]["source"] == "Radio-signed"
    position(65, 32)
    position(0, 32, 2)
    position(0, 13)
    assert s.entries()[0]["lat"] is None
    position(0, 24)
    assert s.entries()[0]["lat"] == 41.6
    receive(3, dict(text="#WX HERE"))
    assert s.entries()[0]["lon"] == -93.625
    receive(4, dict(text="#POWER NOLOC | drill"))
    assert s.entries()[0]["lat"] is None and s.entries()[0]["source"] == "Unsigned"
    receive(5, dict(portnum="ALERT_APP", payload=b"#SOS"))
    assert s.entries()[0]["kind"] == "SOS"
    with pytest.raises(ValueError):
        s.update(s.entries()[0]["id"], "Verified")
    receive(6, dict(text=" #FIRE "))
    assert s.entries()[0]["kind"] == "CHAT" and s.entries()[0]["body"] == " #FIRE "


def test_reconnect_drains_only_bound_interface():
    store = Store(":memory:")
    radio = Radio(store, None, 1)
    current = SimpleNamespace(localNode=SimpleNamespace(nodeNum=4))
    other = SimpleNamespace(localNode=SimpleNamespace(nodeNum=2))
    packet = {
        "channel": 1,
        "from": 8,
        "to": 0xFFFFFFFF,
        "id": 42,
        "decoded": {"text": "#ROAD 41.60080,-93.62576 | Drill"},
    }
    radio._incoming(packet, current)
    radio._incoming(dict(packet, id=44), other)
    assert store.entries() == []
    radio._activate(current)
    radio._incoming(packet, current)
    assert len(store.entries()) == 1


def test_upgrade_previous_database(tmp_path):
    import sqlite3

    path = tmp_path / "desktop.sqlite"
    with sqlite3.connect(path) as conn:
        conn.execute("""create table entries (id integer primary key,created real,body text,kind text,location text,
        detail text,lon real,lat real,origin text,status text,packet text,delivery text)""")
        conn.execute(
            "insert into entries (body,status) values ('#FIRE HERE','Declined')"
        )
    row = Store(path).entries()[0]
    assert row["source"] == "Unsigned" and row["status"] == "Declined"


def test_damaged_text_wire_limit_and_embedded_zero():
    store = Store(":memory:")
    radio = Radio(store, None, 1)
    radio.device = SimpleNamespace(localNode=SimpleNamespace(nodeNum=1))
    payload = b"#SOS NOLOC | " + b"\x00end\xff"
    payload = payload.ljust(233, b"!")
    for raw in (payload, payload, payload + b"!", None, "bad"):
        radio.receive(
            {
                "from": 5,
                "to": 0xFFFFFFFF,
                "channel": 1,
                "id": 1,
                "decoded": {"portnum": "ALERT_APP", "payload": raw},
            },
            radio.device,
        )
    (entry,) = store.entries()
    assert entry["body"] == payload.decode("utf-8", "replace")
    assert entry["kind"] == "SOS" and entry["source"] == "Unsigned"
    with pytest.raises(ValueError):
        store.add(entry["body"])


@pytest.mark.parametrize("early", [True, False])
def test_repaired_display_cannot_take_signature_of_literal_replacement(tmp_path, early):
    from station import signing

    key, _ = signing.create("Demo", "temporary drill phrase")
    body, frame = signing.sign(key, "#FIRE NOLOC | Drill �")
    path = tmp_path / "station"
    store = Store(path)
    if early:
        store.companion(5, frame)
    radio = Radio(store, None, 1)
    radio.device = SimpleNamespace(localNode=SimpleNamespace(nodeNum=1))
    radio.receive(
        {
            "from": 5,
            "to": 0xFFFFFFFF,
            "channel": 1,
            "id": 1,
            "decoded": {"payload": body.encode().replace("�".encode(), b"\xff")},
        },
        radio.device,
    )
    store.db.close()
    store = Store(path)
    store.companion(5, frame)
    (entry,) = store.entries()
    assert entry["body"] == body and entry["source"] == "Unsigned"
    store.add(body, "Mesh", "5/2")
    assert [r["source"] for r in store.entries()] == ["App-signed", "Unsigned"]
