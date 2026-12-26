import json
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from station import weather
from station.api import make_app
from station.protocol import interpret
from station.store import Store
from station.weather import (
    COUNTIES,
    Settings,
    Weather,
    read_header,
    read_message,
    repair,
    write_message,
)

NOW = datetime(2026, 6, 1, 0, 20, tzinfo=timezone.utc).timestamp()
TOR = "ZCZC-WXR-TOR-019153-019049+0045-1520015-KDMX/NWS-"
EXAMPLES = json.loads(
    (
        Path(__file__).parents[2] / "docs/message-format/weather-alerts.json"
    ).read_text(encoding="utf-8")
)


def live(event="TOR", ago=300, length="0045", counties="-019153", issuer="KDMX/NWS"):
    at = datetime.fromtimestamp(time.time() - ago, timezone.utc)
    return f"ZCZC-WXR-{event}{counties}+{length}-{at:%j%H%M}-{issuer}-"


def station(can_send=True, **settings):
    w = Weather(Store(":memory:"), can_send)
    w.configure(Settings(send=can_send, **settings))
    return w


def queued(w):
    return [
        r[0]
        for r in w.db.execute("select body from entries where delivery='Queued'")
    ]


def test_header():
    a = read_header(TOR, NOW)
    assert (a.event, a.minutes, a.issuer) == ("TOR", 45, "KDMX-NWS")
    assert a.counties == ("019153", "019049")
    assert a.start == datetime(2026, 6, 1, 0, 15, tzinfo=timezone.utc).timestamp()
    for bad in (
        "",
        "NNNN",
        TOR.replace("152", "367"),
        TOR.replace("0015", "2515"),
        TOR.replace("0045", "0000"),
        TOR.replace("0045", "0075"),
        TOR.replace("019153", "01915"),
        TOR[:-12],
    ):
        assert read_header(bad, NOW) is None


def test_new_year():
    new_year = datetime(2027, 1, 1, 0, 5, tzinfo=timezone.utc).timestamp()
    old = read_header(TOR.replace("1520015", "3652350"), new_year)
    assert old.start == new_year - 15 * 60
    before = datetime(2026, 12, 31, 23, 55, tzinfo=timezone.utc).timestamp()
    assert read_header(TOR.replace("1520015", "0010001"), before).start == before + 360


@pytest.mark.parametrize("case", EXAMPLES["alerts"], ids=lambda c: c["name"])
def test_examples(case):
    if weather.LOCAL is None:
        pytest.skip("This computer has no time zone list")
    alert = read_header(case["header"], case["heard"])
    text = write_message(alert, case["counties"], case["heard"])
    assert text == case["message"]
    if text:
        assert len(text.encode()) <= 165
        found = read_message(text, case["heard"])
        assert found.key == alert.key
        reading = interpret(text)
        assert (reading.kind, reading.location) == ("WEATHER", "NOLOC")
        assert reading.lon is None


@pytest.mark.parametrize("text", EXAMPLES["not_alerts"])
def test_not_alerts(text):
    assert read_message(text, NOW) is None


def test_repair():
    copies = [TOR.replace("TOR", "TXR"), TOR.replace("KDMX", "KDM?"), "?" + TOR[1:]]
    assert repair(copies) == TOR
    assert repair(copies[:2]) == repair([*copies[:2], TOR[1:]]) == ""
    assert repair([TOR, TOR.replace("TOR", "SVR"), TOR.replace("TOR", "FFW")]) == ""


def test_decoder_lines():
    w = station(False)
    now = time.time()
    good = live()
    w.decoded("EAS (part): " + good + "\n", now)
    assert not w.active()
    for copy in ("?" + good[1:], good.replace("TOR", "TXR"), good.replace("WXR", "W?R")):
        w.decoded("EAS (part): Z" + copy[1:] if copy[0] == "?" else "EAS (part): " + copy, now)
    assert len(w.active()) == 1
    w.decoded("EAS: NNNN")
    w.decoded("EAS: " + good)
    assert len(w.active()) == 1


def test_sends_once_and_only_whats_chosen():
    w = station()
    assert w.heard(live())
    assert w.heard(live()) is None
    assert len(queued(w)) == 1
    w.heard(live("TOA"))
    w.heard(live(counties="-019049"))
    for test in weather.TESTS:
        w.heard(live(test, issuer="K" + test))
    w.heard(live(ago=7200))
    w.heard(live(ago=3 * 86400, length="9900"))
    assert "clock looks wrong" in w.problem
    assert len(queued(w)) == 1
    w.heard(live("SVR"))
    assert w.problem == "" and len(queued(w)) == 2


def test_part_of_a_county_and_the_whole_state():
    for code in ("-119153", "-019000", "-000000"):
        w = station()
        w.heard(live(counties=code))
        assert ": Polk [SAME" in queued(w)[0]


def test_off_until_turned_on():
    w = Weather(Store(":memory:"), True)
    assert not w.settings.send and not w.settings.listen
    w.heard(live())
    assert w.active() and not queued(w)


def test_first_in_line_and_never_late():
    w = station()
    w.store.add("#INFO NOLOC | Earlier", "You", delivery="Queued")
    w.heard(live())
    sent = []
    w.store.dispatch(lambda body: sent.append(body) or "Handed to radio")
    assert "Tornado Warning" in sent[0]
    w.heard(live("SVR"))
    w.db.execute("update entries set urgent=? where body like '%SVR%'", (time.time() - 1,))
    w.store.dispatch(lambda body: sent.append(body) or "Handed to radio")
    assert sent[1] == "#INFO NOLOC | Earlier"
    assert not w.store.dispatch(lambda body: sent.append(body))


def test_someone_else_sent_it_first():
    other = station(counties=["019153", "019049"])
    line = live(counties="-019153-019049")
    other.heard(line)
    message = queued(other)[0]
    w = station()
    w.store.add(message, "Mesh", "9/1")
    assert [a["source"] for a in w.active()] == ["mesh"]
    w.heard(line)
    assert not queued(w)
    assert [a["source"] for a in w.active()] == ["receiver"]


def test_mesh_alerts_end_and_can_be_declined():
    message = write_message(read_header(live(), time.time()), ["019153"], time.time())
    w = station(False)
    rid = w.store.add(message, "Mesh", "9/1")
    assert w.active() and not w.active(time.time() + 3600)
    w.store.update(rid, "Declined")
    assert not w.active()


def test_silence_is_reported(monkeypatch):
    w = station(False)
    monkeypatch.setattr(weather.shutil, "which", lambda name: None)
    w.configure(Settings(listen=True))
    assert w.info()["status"] == "Not listening"
    assert "Install rtl_fm and multimon-ng" in w.problem
    w.heard(live("RWT"))
    assert not w.info()["quiet"]
    w.db.execute("update weather_alerts set heard=heard-10*86400")
    assert w.info()["quiet"]


@pytest.mark.skipif(sys.platform == "win32", reason="Uses shell scripts")
def test_receiver_pipeline(tmp_path, monkeypatch):
    """Pretend programs: sound goes in, a line comes out, then the receiver is unplugged."""
    (tmp_path / "rtl_fm").write_text("#!/bin/sh\nhead -c 9000 /dev/zero\nsleep 1\n")
    (tmp_path / "multimon-ng").write_text(
        f"#!/bin/sh\nhead -c 4410 >/dev/null\necho 'EAS: {live()}'\ncat >/dev/null\n"
    )
    for name in ("rtl_fm", "multimon-ng"):
        (tmp_path / name).chmod(0o755)
    monkeypatch.setenv("PATH", f"{tmp_path}:/usr/bin:/bin")
    w = station()
    w.configure(Settings(listen=True, send=True))
    try:
        for state in ("Listening", "Not listening"):
            deadline = time.monotonic() + 8
            while w.status != state and time.monotonic() < deadline:
                time.sleep(0.02)
            assert w.status == state
        assert "plugged in" in w.problem
        assert len(queued(w)) == 1
    finally:
        w.stop()


def test_settings():
    w = Weather(Store(":memory:"))
    for bad in (
        dict(channel="162.551"),
        dict(counties=[]),
        dict(counties=["017031"]),
        dict(events=["RWT"]),
        dict(events=["XXX"]),
        dict(send=True),
    ):
        with pytest.raises(ValueError):
            w.configure(Settings(**bad))
    assert len(COUNTIES) == 99


def test_practice_alerts_never_reach_a_real_radio():
    web = dict(base_url="http://127.0.0.1", headers={"X-Decentral": "1"})
    line = {"line": live()}
    for uri in (None, "usb:/dev/none"):
        app = TestClient(make_app(":memory:", uri), **web)
        assert app.post("/api/weather/drill", json=line).status_code == 403
    app = TestClient(make_app(":memory:", test_mesh=True), **web)
    settings = Settings(send=True).model_dump()
    assert app.post("/api/weather", json=settings).status_code == 200
    assert app.post("/api/weather/drill", json=line).json() is True
    state = app.get("/api/state").json()
    assert any("| DRILL Tornado Warning" in e["body"] for e in state["entries"])
    assert state["weather"]["alerts"][0]["sent"]
    assert state["weather"]["alerts"][0]["drill"]
    other = station(False)
    body = next(e["body"] for e in state["entries"] if "DRILL" in e["body"])
    other.store.add(body, "Mesh", "9/1")
    assert other.active()[0]["drill"]


def sound(header, rate=22050):
    """The digital part of an alert as raw samples, three times. For the decoder only: never play it."""
    import math
    import struct

    bits = [
        byte >> i & 1 for byte in b"\xab" * 16 + header.encode() for i in range(8)
    ]
    samples, phase = [0] * rate, 0.0
    for _ in range(3):
        for n in range(int(len(bits) * rate / 520.83)):
            mark = bits[min(int(n * 520.83 / rate), len(bits) - 1)]
            phase += 2 * math.pi * (2083.3 if mark else 1562.5) / rate
            samples.append(int(12000 * math.sin(phase)))
        samples += [0] * rate
    return struct.pack(f"<{len(samples)}h", *samples)


@pytest.mark.skipif(
    not weather.shutil.which("multimon-ng"), reason="multimon-ng isn't installed"
)
def test_real_decoder(tmp_path, monkeypatch):
    """Alert sound through the real decoder to a message waiting for the radio."""
    import os

    (tmp_path / "sound.raw").write_bytes(sound(live(counties="-019153-019049")))
    (tmp_path / "rtl_fm").write_text(
        f"#!/bin/sh\ncat {tmp_path}/sound.raw\nsleep 20\n"
    )
    (tmp_path / "rtl_fm").chmod(0o755)
    monkeypatch.setenv("PATH", f"{tmp_path}:{os.environ['PATH']}")
    w = station()
    w.configure(Settings(listen=True, send=True))
    try:
        deadline = time.monotonic() + 15
        while not queued(w) and time.monotonic() < deadline:
            time.sleep(0.05)
        assert len(queued(w)) == 1
        assert "Tornado Warning" in queued(w)[0]
    finally:
        w.stop()


SQUARE = [[-93.7, 41.5], [-93.5, 41.5], [-93.5, 41.7], [-93.7, 41.5]]


def online(event="Tornado Warning", minutes=30, counties=("019153",), **changes):
    ends = datetime.fromtimestamp(time.time() + minutes * 60, timezone.utc).isoformat()
    p = dict(
        id=f"urn:{event}",
        status="Actual",
        messageType="Alert",
        event=event,
        ends=ends,
        geocode={"SAME": list(counties)},
        parameters={"VTEC": ["/O.NEW.KDMX.TO.W.0007.260601T0015Z-260601T0100Z/"]},
    )
    shape = dict(type="Polygon", coordinates=[SQUARE])
    return dict(properties={**p, **changes}, geometry=changes.pop("geometry", shape))


def test_storm_outline_joins_the_radio_alert():
    w = station()
    w.heard(live())
    w.online.get = lambda: dict(features=[online(), online("Flood Advisory")])
    w.online.check()
    storm, other = sorted(w.active(), key=lambda a: a["source"] != "receiver")
    assert (storm["source"], storm["areas"]) == ("receiver", [SQUARE])
    assert (other["source"], other["sent"]) == ("online", False)
    assert len(queued(w)) == 1
    # Cancelled early: still shown, with a note.
    w.online.get = lambda: dict(features=[])
    w.online.check()
    assert [(a["title"], a["unlisted"]) for a in w.active()] == [
        ("Tornado Warning", True)
    ]


def test_other_storms_are_not_mixed_up():
    w = station()
    w.heard(live())
    far = online(counties=["019001"])
    elsewhere = online(
        id="urn:2", parameters={"VTEC": ["/O.NEW.KOAX.TO.W.0007.0-0/"]}
    )
    w.online.get = lambda: dict(features=[far, elsewhere])
    w.online.check()
    assert sorted(a["source"] for a in w.active()) == ["online", "online", "receiver"]
    assert not next(a for a in w.active() if a["source"] == "receiver")["areas"]


def test_no_internet_and_old_news():
    w = station()
    w.heard(live())
    w.online.get = lambda: dict(features=[online()])
    w.online.check()
    w.online.get = lambda: 1 / 0
    w.online.check()
    assert "Can't reach" in w.info()["onlineProblem"]
    assert w.active()[0]["areas"]
    w.online.checked -= 600
    assert not w.active()[0]["areas"] and not w.active()[0]["unlisted"]


def test_strange_feeds():
    from station.weather_online import read_feed

    for bad in ([], {}, dict(features=3), None):
        with pytest.raises(ValueError):
            read_feed(bad)
    odd = [
        None,
        dict(properties=None),
        online(status="Test"),
        online(messageType="Cancel"),
        online(ends=None),
        online(ends="soon"),
        online(geocode=None),
        online(event=7),
    ]
    assert read_feed(dict(features=odd)) == []
    for shape in (
        None,
        dict(type="Point", coordinates=[1, 2]),
        dict(type="Polygon", coordinates=[]),
        dict(type="Polygon", coordinates=[[["a", 1]] * 4]),
        dict(type="Polygon", coordinates=[[[1, 999]] * 4]),
    ):
        feature = {**online(), "geometry": shape}
        assert read_feed(dict(features=[feature]))[0]["areas"] == []


def test_online_only_when_asked():
    w = Weather(Store(":memory:"))
    asked = []
    w.online.get = lambda: asked.append(1) or dict(features=[])
    w.start()
    time.sleep(0.05)
    assert not asked
    w.configure(Settings(online=True))
    time.sleep(0.1)
    assert asked
    w.configure(Settings())
    assert w.online.running is None and not w.info()["checked"]
