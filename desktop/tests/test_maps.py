import json
import sqlite3
import shutil
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from station.api import make_app
from station.store import Store

MAPS = Path(__file__).resolve().parents[1] / "maps"
STORY = MAPS / "story-county.diamap"
LINN = MAPS / "linn-county.diamap"


def test_home_and_restart(tmp_path):
    path = tmp_path / "workspace"
    s = Store(path)
    s.maps.install(STORY)
    s.maps.install(LINN)
    msg = "#ROAD Lincoln Way & Grand Avenue | Detour"
    s.add(msg)
    assert s.entries()[0]["lon"] is None and "Ames" in s.entries()[0]["note"]
    s.maps.action("story-county", "home")
    s.db.close()
    s = Store(path)
    s.add(msg)
    new, old = s.entries()
    assert new["lon"] == -93.62019 and old["lon"] is None
    s.update(old["id"], "Place", -91.665, 41.978)
    s.maps.action("story-county", "remove")
    assert s.maps.home == "desmoines"
    assert s.entries()[0]["lon"] == new["lon"]
    # Pins can go anywhere on Earth, with or without a detailed map there.
    s.update(old["id"], "Place", 174.777, -41.289)
    assert s.entries()[1]["lat"] == -41.289
    for lon, lat in [(181, 0), (0, 91), (float("nan"), 0)]:
        with pytest.raises(ValueError):
            s.update(old["id"], "Place", lon, lat)


def test_upload_and_tiles(tmp_path):
    with TestClient(make_app(tmp_path / "workspace"), base_url="http://127.0.0.1") as c:
        assert c.post("/api/maps", content=b"").status_code == 403
        c.headers["x-decentral"] = "1"
        assert c.post("/api/maps", content=STORY.read_bytes()).is_success
        (region,) = c.get("/api/maps").json()
        assert region["id"] == "story-county" and region["places"]
        with sqlite3.connect(STORY) as src:
            z, x, y = src.execute(
                "select zoom_level,tile_column,tile_row from tiles limit 1"
            ).fetchone()
        url = f"/api/maps/story-county/{z}/{x}/{2**z - 1 - y}"
        assert c.get(url).content
        assert c.post("/api/maps/story-county/home").is_success
        assert c.get("/api/state").json()["mapHome"] == "story-county"
        assert c.post("/api/maps/story-county/remove").is_success
        assert c.get(url).status_code == 204


@pytest.mark.parametrize(
    "sql",
    [
        "update metadata set value='2' where name='dia_version'",
        "update metadata set value='desmoines' where name='dia_id'",
        "update metadata set value='999,999' where name='center'",
        "update files set data=x'00'",
        "update tiles set tile_data=x'00' where rowid=(select max(rowid) from tiles)",
        "drop table tiles;create view tiles as select 1",
    ],
)
def test_bad_replacement(tmp_path, sql):
    bad = tmp_path / "bad"
    shutil.copyfile(STORY, bad)
    with sqlite3.connect(bad) as db:
        db.executescript(sql)
    with TestClient(make_app(tmp_path / "station"), base_url="http://127.0.0.1") as c:
        c.headers["x-decentral"] = "1"
        initial = c.post("/api/maps", content=STORY.read_bytes()).json()
        assert c.post("/api/maps", content=bad.read_bytes()).status_code == 400
        assert c.get("/api/state").json()["regions"] == [initial]


SHARED = Path(__file__).resolve().parents[2] / "tools/map/cases.json"
CASES = json.loads(SHARED.read_text(encoding="utf-8"))["cases"]


@pytest.mark.parametrize("case", CASES, ids=[c["name"] for c in CASES])
def test_shared_cases(tmp_path, case):
    path = tmp_path / "map"
    shutil.copyfile(STORY, path)
    with sqlite3.connect(path) as db:
        db.executescript(case["sql"])
    with TestClient(make_app(tmp_path / "station"), base_url="http://127.0.0.1") as c:
        c.headers["x-decentral"] = "1"
        assert c.post("/api/maps", content=path.read_bytes()).is_success == case["accept"]


def test_known_antennas(tmp_path):
    path = tmp_path / "map"
    shutil.copyfile(STORY, path)
    with sqlite3.connect(path) as db:
        db.executescript(next(c for c in CASES if c["name"] == "known antennas")["sql"])
    station = tmp_path / "station"
    s = Store(station)
    # A workspace from before antennas had no column for them.
    with s.db:
        s.db.execute("alter table regions drop column antennas")
    s.db.close()
    with TestClient(make_app(station), base_url="http://127.0.0.1") as c:
        c.headers["x-decentral"] = "1"
        c.post("/api/maps", content=path.read_bytes())
        c.post("/api/maps", content=LINN.read_bytes())
        linn, story = c.get("/api/maps").json()
        assert linn["known"] is None
        assert story["known"]["source"] == "example.org"
        first, second = story["known"]["antennas"]
        assert (first["name"], first["within"], first["relay"]) == ("Example relay", 1459.5, True)
        assert second["name"] == "Radio !00000001" and second["within"] is None
        # They never become radios on this mesh, or reports.
        state = c.get("/api/state").json()
        assert state["antennas"] == [] and state["entries"] == []
        # A newer copy without a list takes the old list away.
        c.post("/api/maps", content=STORY.read_bytes())
        assert c.get("/api/maps").json()[1]["known"] is None
        assert c.get("/api/world").json()["type"] == "FeatureCollection"
