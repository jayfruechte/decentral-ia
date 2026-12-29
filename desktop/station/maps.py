"""Workspace-local copies of checked DIA map data. Never serve the input database."""

import json
import math
import re
import sqlite3
import tempfile
import uuid
import zlib
from collections import defaultdict
from contextlib import closing
from pathlib import Path

from fastapi import HTTPException, Request, Response
from starlette.concurrency import run_in_threadpool

from .protocol import CENTRAL, CORNERS, street

MAX_FILE = 200_000_000
MAX_ANTENNAS = 5000


def inside(bounds, x, y, pad=0):
    return (
        bounds[0] - pad <= x <= bounds[2] + pad
        and bounds[1] - pad <= y <= bounds[3] + pad
    )


def require(ok):
    if not ok:
        raise ValueError("Invalid or unsupported .diamap file")


def inflate(blob, limit, bits=15):
    require(type(blob) is bytes)
    stream = zlib.decompressobj(bits)
    raw = stream.decompress(blob, limit + 1)
    require(stream.eof and not stream.unused_data and 0 < len(raw) <= limit)
    return raw


def corners(data, bounds):
    index = defaultdict(list)
    names = data["streets"]
    require(
        isinstance(names, list)
        and len(names) <= 100000
        and len(data["crossings"]) <= 200000
    )
    require(all(isinstance(n, str) and 0 < len(n) <= 200 for n in names))
    keys = list(map(street, names))
    for i, j, lat, lon in data["crossings"]:
        require(
            all(type(n) is int for n in (i, j, lat, lon))
            and 0 <= i < len(keys)
            and 0 <= j < len(keys)
        )
        p = lon / 100000, lat / 100000
        require(inside(bounds, *p, 0.1))
        for a, b in [(keys[i], keys[j]), (keys[j], keys[i])]:
            index[a[0], b[0]].append((a, b, p))
    return index


def known_antennas(source, bounds):
    """Radios a public node map showed there when the file was made. Optional."""
    row = source.execute(
        "select data from files where name='antennas.json' limit 1"
    ).fetchone()
    if not row:
        return None
    data = json.loads(inflate(row[0], 40_000_000))
    origin, date, found = data["source"], data["date"], data["antennas"]
    require(isinstance(origin, str) and 0 < len(origin.strip()) <= 60)
    require(origin.isprintable() and isinstance(date, str) and len(date) < 40)
    require(isinstance(found, list) and len(found) <= MAX_ANTENNAS)

    def number(v):
        return type(v) in (int, float) and math.isfinite(v)

    antennas = []
    for a in found:
        name, short = a.get("name", ""), a.get("short", "")
        within, heard = a.get("within"), a.get("heard")
        relay = a.get("relay", False)
        require(type(a["id"]) is int and 0 < a["id"] < 2**32)
        require(isinstance(name, str) and len(name) <= 40)
        require(isinstance(short, str) and len(short) <= 4)
        require(number(a["lat"]) and number(a["lon"]))
        require(inside(bounds, a["lon"], a["lat"], 0.1))
        require(within is None or number(within) and within > 0)
        require(heard is None or number(heard) and heard >= 0)
        require(type(relay) is bool)
        antennas.append(
            dict(
                id=a["id"],
                name=name.strip() or f"Radio !{a['id']:08x}",
                short=short.strip(),
                lat=a["lat"],
                lon=a["lon"],
                within=within,
                relay=relay,
                heard=heard,
            )
        )
    return dict(source=origin.strip(), date=date, antennas=antennas)


def read_package(source):
    source.execute("pragma trusted_schema=off")
    source.execute("pragma query_only=on")
    source.setlimit(sqlite3.SQLITE_LIMIT_LENGTH, 40_001_000)
    source.setlimit(sqlite3.SQLITE_LIMIT_ATTACHED, 0)
    tables = {r[1] for r in source.execute("pragma main.table_list") if r[2] == "table"}
    require({"metadata", "tiles", "files"} <= tables)
    facts = dict(source.execute("select name,value from metadata limit 50"))
    key = facts["dia_id"]
    require(re.fullmatch("[a-z0-9][a-z0-9-]{0,39}", key) and key != "desmoines")
    require(facts["dia_version"] == "1" and facts["format"] == "pbf")
    name = facts["name"].strip()
    require(
        0 < len(name) <= 60
        and name.isprintable()
        and isinstance(facts["dia_date"], str)
        and len(facts["dia_date"]) < 40
    )
    bounds = list(map(float, facts["bounds"].split(",")))
    center = list(map(float, facts["center"].split(",")[:2]))
    w, s, e, n = bounds
    require(
        -180 <= w < e <= 180
        and -85 < s < n < 85
        and e - w <= 3
        and n - s <= 3
        and len(center) == 2
        and inside(bounds, *center)
    )

    def read(name):
        (raw,) = source.execute(
            "select data from files where name=? limit 1", (name,)
        ).fetchone()
        return json.loads(inflate(raw, 40_000_000))

    streets = read("streets.json")
    index = corners(streets, bounds)
    places = read("useful.json")["places"]
    require(isinstance(places, list) and len(places) <= 5000)
    for p in places:
        require(
            p["kind"]
            in ("hospital", "library", "pharmacy", "drinking_water", "fire_station")
        )
        require(all(type(p[k]) in (int, float) for k in ("lon", "lat")))
        require(inside(bounds, p["lon"], p["lat"], 0.1))
        for field in ("phone", "address", "name"):
            require(
                isinstance(p.get(field, ""), str)
                and len(p.get(field, "")) <= (40 if field == "phone" else 200)
            )
    info = dict(
        id=key,
        name=name,
        bounds=bounds,
        center=center,
        date=facts["dia_date"],
        revision=uuid.uuid4().hex,
    )
    places = [
        {k: p[k] for k in ("kind", "lat", "lon", "name", "address", "phone") if k in p}
        for p in places
    ]
    return info, streets, index, places, known_antennas(source, bounds)


def tiles(source, key):
    count = 0
    remaining = 1_000_000_000
    for z, x, y, blob in source.execute(
        "select zoom_level,tile_column,tile_row,tile_data from tiles"
    ):
        count += 1
        require(count <= 60000 and all(type(k) is int for k in (x, y, z)))
        require(8 <= z <= 14 and 0 <= x < 2**z and 0 <= y < 2**z)
        require(len(blob) <= 1_000_000 and blob[:4] == b"\x1f\x8b\x08\x00")
        remaining -= len(inflate(blob, 8_000_000, 31))
        require(remaining >= 0)
        yield key, z, x, 2**z - 1 - y, blob
    require(count)


class Maps:
    def __init__(self, db):
        self.db = db
        db.execute(
            "create table if not exists regions(id text primary key,info text,streets text,places text,home integer)"
        )
        columns = [r[1] for r in db.execute("pragma table_info(regions)")]
        if "antennas" not in columns:
            db.execute("alter table regions add column antennas text")
        db.execute(
            "create table if not exists map_tiles(id text,z integer,x integer,y integer,data blob,primary key(id,z,x,y))"
        )
        self.indices = {}
        self.home = "desmoines"
        self.infos = {}
        for key, info, streets, home in db.execute(
            "select id,info,streets,home from regions"
        ):
            self.infos[key] = json.loads(info)
            self.indices[key] = corners(json.loads(streets), self.infos[key]["bounds"])
            if home:
                self.home = key

    def install(self, path):
        require(path.stat().st_size <= MAX_FILE)
        with closing(
            sqlite3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True)
        ) as src:
            info, streets, index, places, antennas = read_package(src)
            key = info["id"]
            with self.db:
                self.db.execute("delete from map_tiles where id=?", (key,))
                self.db.executemany(
                    "insert into map_tiles values(?,?,?,?,?)", tiles(src, key)
                )
                self.db.execute(
                    "insert or replace into regions(id,info,streets,places,home,antennas) values(?,?,?,?,?,?)",
                    (
                        key,
                        json.dumps(info),
                        json.dumps(streets),
                        json.dumps(places),
                        key == self.home,
                        json.dumps(antennas) if antennas else None,
                    ),
                )
            self.infos[key] = info
            self.indices[key] = index
            return info

    def action(self, key, action):
        require(key in self.infos or key == "desmoines" and action == "home")
        with self.db:
            if action == "home":
                self.db.execute("update regions set home=(id=?)", (key,))
                self.home = key
            elif action == "remove":
                self.db.execute("delete from map_tiles where id=?", (key,))
                self.db.execute("delete from regions where id=?", (key,))
                del self.infos[key], self.indices[key]
                if key == self.home:
                    self.home = "desmoines"
            else:
                raise ValueError

    def contains(self, x, y):
        """Anywhere on Earth. A place without a detailed map still has coordinates."""
        return inside([-180, -90, 180, 90], x, y)

    def areas(self):
        areas = {"desmoines": ("Des Moines", CENTRAL, CORNERS)}
        for k, m in self.infos.items():
            areas[k] = m["name"], m["center"], self.indices[k]
        return [areas.pop(self.home), *areas.values()]


def register(app, store):
    maps = store.maps

    @app.get("/api/maps")
    def listing():
        with store.lock:
            return [
                dict(
                    maps.infos[k],
                    places=json.loads(p),
                    known=json.loads(a) if a else None,
                )
                for k, p, a in store.db.execute(
                    "select id,places,antennas from regions order by id"
                )
            ]

    @app.get("/api/maps/{key}/{z}/{x}/{y}")
    def tile(key: str, z: int, x: int, y: int):
        if not (8 <= z <= 14 and 0 <= x < 2**z and 0 <= y < 2**z):
            return Response(status_code=404)
        with store.lock:
            row = store.db.execute(
                "select data from map_tiles where id=? and z=? and x=? and y=?",
                (key, z, x, y),
            ).fetchone()
        if not row:
            return Response(status_code=204)
        return Response(
            row[0],
            media_type="application/vnd.mapbox-vector-tile",
            headers={"Content-Encoding": "gzip"},
        )

    @app.post("/api/maps/{key}/{action}")
    def change(key: str, action: str):
        with store.lock:
            try:
                maps.action(key, action)
            except ValueError:
                raise HTTPException(400, "Unknown map or action")
        return True

    @app.post("/api/maps")
    async def upload(request: Request):
        def install(path):
            with store.lock:
                return maps.install(path)

        try:
            with tempfile.TemporaryDirectory() as folder:
                path = Path(folder) / "incoming"
                with path.open("wb") as f:
                    async for chunk in request.stream():
                        if f.tell() + len(chunk) > MAX_FILE:
                            raise HTTPException(413, "Map exceeds 200 MB")
                        f.write(chunk)
                return await run_in_threadpool(install, path)
        except (
            sqlite3.Error,
            ValueError,
            TypeError,
            KeyError,
            IndexError,
            AttributeError,
            RecursionError,
            OverflowError,
            zlib.error,
            OSError,
        ):
            raise HTTPException(
                400, "Invalid, incomplete or unsupported .diamap file. No maps changed."
            )
