import pytest
from fastapi.testclient import TestClient

from station import known
from station.api import make_app

RADIO = dict(
    longName="Example\u0007 relay",
    shortName="RLYXX",
    latitude=420300000,
    longitude=-936200000,
    role="ROUTER",
    precision=14,
    seenBy={"a": 5, "b": 9},
)


def test_reads_what_it_can_and_leaves_out_people():
    nodes = {
        "7": RADIO,
        "8": RADIO | dict(role="TRACKER"),
        "9": RADIO | dict(latitude=0, longitude=0),
        "x": RADIO,
        "99999999999": RADIO,
        "10": RADIO | dict(longName=None, role="CLIENT", precision=0, seenBy=None),
        "11": "text",
        "12": RADIO | dict(latitude="1"),
        "13": RADIO | dict(latitude=float("nan")),
    }
    first, second = known.read(nodes)
    assert first == dict(
        id=7, name="Example relay", short="RLYX", lat=42.03, lon=-93.62,
        within=1459.1, relay=True, heard=9,
    )
    assert second["name"] == "Radio !0000000a"
    assert second["within"] is None and second["heard"] is None
    for bad in ([], {}, {"8": nodes["8"]}, "text"):
        with pytest.raises(ValueError):
            known.read(bad)


def test_only_when_asked_and_kept_when_offline(monkeypatch, tmp_path):
    asked = []

    def answer():
        asked.append(1)
        if len(asked) > 1:
            raise OSError("no internet")
        return {"7": RADIO}

    monkeypatch.setattr(known, "fetch", answer)
    path = tmp_path / "station"
    with TestClient(make_app(path), base_url="http://127.0.0.1") as c:
        assert c.get("/api/known").json() is None and not asked
        assert c.post("/api/known").status_code == 403
        c.headers["x-decentral"] = "1"
        assert c.post("/api/known").json() == dict(count=1)
        kept = c.get("/api/known").json()
        assert kept["source"] == "meshmap.net" and len(kept["antennas"]) == 1
        # Not radios on this mesh.
        assert c.get("/api/state").json()["antennas"] == []
        assert c.post("/api/known").status_code == 502
        assert c.get("/api/known").json() == kept
    with TestClient(make_app(path), base_url="http://127.0.0.1") as c:
        assert c.get("/api/known").json() == kept and len(asked) == 2
        c.post("/api/known/remove", headers={"x-decentral": "1"})
        assert c.get("/api/known").json() is None
