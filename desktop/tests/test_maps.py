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
    with pytest.raises(ValueError):
        s.update(old["id"], "Place", -93.62, 42.03)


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
