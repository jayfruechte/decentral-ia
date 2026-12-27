import json
import time
from types import SimpleNamespace

from fastapi.testclient import TestClient

from station.antennas import listing
from station.api import make_app
from station.radio import Radio
from station.store import Store

NOW = 1_800_000_000


def device(**nodes):
    return SimpleNamespace(
        localNode=SimpleNamespace(nodeNum=1),
        nodesByNum={int(k[1:]): v for k, v in nodes.items()},
    )


def place(lat=416000000, lon=-936250000, **more):
    return dict(latitudeI=lat, longitudeI=lon, **more)


def test_says_how_exact_and_how_old():
    found = listing(
        device(
            n1=dict(position=place(precisionBits=32, time=NOW - 5)),
            n2=dict(
                user=dict(longName="  Roof ", shortName="ROOF!", role="ROUTER"),
                position=place(precisionBits=13, time=NOW - 90, locationSource="LOC_MANUAL"),
                lastHeard=NOW - 30,
                viaMqtt=True,
            ),
            n3=dict(user=dict(longName="Attic"), position=place(time=0)),
        ),
        NOW,
    )
    mine, attic, roof = found
    assert mine["mine"] and mine["name"] == "Radio !00000001" and mine["within"] < 1
    # Not saying how exact it is doesn't make it exact.
    assert attic["within"] is None and attic["placed"] is None and attic["heard"] is None
    assert roof["name"] == "Roof" and roof["short"] == "ROOF"
    assert 2900 < roof["within"] < 2930
    assert (roof["placed"], roof["heard"]) == (NOW - 90, NOW - 30)
    assert roof["fixed"] and roof["relay"] and roof["internet"] and not roof["mine"]


def test_leaves_out_radios_without_a_real_place():
    bad = [
        {},
        dict(position={}),
        dict(position=place(0, 0)),
        dict(position=place(lat=900000001)),
        dict(position=place(lon=float("nan"))),
        dict(position=place(lat="41")),
        dict(position=None, user=None),
    ]
    assert listing(device(**{f"n{i + 2}": n for i, n in enumerate(bad)}), NOW) == []
    assert listing(None) == []
    # A time in the future or from before radios had a clock isn't an age.
    for stamp in (NOW + 5000, 1000, True):
        only = listing(device(n2=dict(position=place(time=stamp))), NOW)
        assert only[0]["placed"] is None


def test_never_saved_or_used_for_here():
    store = Store(":memory:")
    radio = Radio(store, "usb:dummy", 1)
    now = int(time.time())
    radio._activate(device(n5=dict(position=place(time=now))))
    radio.receive(
        {
            "from": 5,
            "to": 0xFFFFFFFF,
            "id": 9,
            "channel": 1,
            "decoded": dict(portnum="TEXT_MESSAGE_APP", text="#FIRE HERE"),
        },
        radio.device,
    )
    assert len(listing(radio.device)) == 1
    assert store.entries()[0]["lat"] is None
    assert not radio.positions
    assert "93625" not in "\n".join(store.db.iterdump())


def test_state_has_them():
    with TestClient(make_app(":memory:", demo=True), base_url="http://localhost") as c:
        found = c.get("/api/state").json()["antennas"]
        assert found[0]["mine"] and all(a["name"].startswith("Drill") for a in found)
    with TestClient(make_app(":memory:"), base_url="http://localhost") as c:
        assert c.get("/api/state").json()["antennas"] == []
        json.dumps(found)
