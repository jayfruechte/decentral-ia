"""Local reception grid. A sender position never describes this receiver."""

import math
import sqlite3
from datetime import date

from fastapi import HTTPException
from pydantic import BaseModel

HEIGHT = 0.0025
WIDTH = 0.0034


def cell(lon, lat):
    return math.floor(lat / HEIGHT), math.floor(lon / WIDTH)


def number(v):
    return type(v) in (int, float) and math.isfinite(v)


def local_fix(device, now):
    # Only the attached radio's own fresh, sufficiently precise fix.
    nodes = getattr(device, "nodesByNum", None) or {}
    p = nodes.get(device.localNode.nodeNum, {}).get("position") or {}
    stamp = p.get("timestamp") or p.get("time")
    if not number(stamp) or abs(now - stamp) > 15:
        return None
    bits = p.get("precisionBits", 0)
    if bits and (type(bits) is not int or not 19 <= bits <= 32):
        return None
    lon, lat = p.get("longitudeI"), p.get("latitudeI")
    if (
        not number(lon)
        or not number(lat)
        or abs(lon) > 1800000000
        or abs(lat) > 850000000
        or lon == lat == 0
    ):
        return None
    return cell(lon / 1e7, lat / 1e7)


def observation(packet, now, connected):
    if packet.get("viaMqtt") or packet.get("viaInternet"):
        return None
    stamp = packet.get("rxTime", 0)
    if not number(stamp) or (abs(now - stamp) > 20 if stamp else connected < 20):
        return None
    rssi = packet.get("rxRssi")
    signal = packet.get("rxSnr", 0)
    if not number(rssi) or not rssi or not number(signal) or abs(signal) > 40:
        return None
    start = packet.get("hopStart", 0)
    return type(start) is int and 0 < start <= 7 and start == packet.get(
        "hopLimit", 0
    ), signal


class Coverage:
    def __init__(self, store, available):
        self.store = store
        self.available = available
        self.mode = "off"
        self.fixed = None
        self.problem = ""
        self.revision = 0
        self.db = store.db
        with store.lock, self.db:
            self.db.execute("""create table if not exists coverage (
              row integer,col integer,direct integer,relayed integer,signal real,day text,primary key(row,col))""")

    def set_mode(self, mode, lon=None, lat=None):
        with self.store.lock, self.db:
            if mode == "clear":
                self.db.execute("delete from coverage")
                self.revision += 1
                mode = "off"
            if mode not in ("off", "gps", "fixed") or (
                mode != "off" and not self.available
            ):
                raise ValueError(
                    "Coverage recording requires a local USB or Bluetooth radio."
                )
            if mode == "fixed" and (
                not number(lon)
                or not number(lat)
                or not self.store.maps.contains(lon, lat)
            ):
                raise ValueError("Center an installed map on the receiver first.")
            self.fixed = cell(lon, lat) if mode == "fixed" else None
            self.mode = mode
            self.problem = (
                "Waiting for a fresh local radio position." if mode == "gps" else ""
            )

    def summary(self):
        with self.store.lock:
            count = self.db.execute("select count(*) from coverage").fetchone()[0]
            return dict(
                available=self.available,
                mode=self.mode,
                count=count,
                revision=self.revision,
                problem=self.problem,
            )

    def rows(self):
        with self.store.lock:
            return [
                dict(r)
                for r in self.db.execute(
                    "select * from coverage order by day desc,row,col"
                )
            ]

    def record(self, packet, device, now, connected):
        with self.store.lock:
            if self.mode == "off" or not self.available:
                return
            heard = observation(packet, now, connected)
            if not heard:
                return
            point = self.fixed or local_fix(device, now)
            if point is None:
                self.problem = "Waiting for a fresh local radio position."
                return
            try:
                self.add(point, *heard)
                self.problem = ""
            except sqlite3.Error:
                self.problem = "Could not save coverage. Recording stopped."
                self.mode = "off"
                self.fixed = None

    def add(self, point, direct, snr):
        with self.store.lock, self.db:
            d, r, signal = self.db.execute(
                "select direct,relayed,signal from coverage where row=? and col=?",
                point,
            ).fetchone() or (0, 0, None)
            if direct:
                d = min(99, d + 1)
                signal = snr if signal is None else signal + (snr - signal) / min(d, 20)
            else:
                r = min(99, r + 1)
            self.db.execute(
                "insert or replace into coverage values(?,?,?,?,?,?)",
                (*point, d, r, signal, date.today().isoformat()),
            )
            self.revision += 1


class Mode(BaseModel):
    mode: str
    lon: float | None = None
    lat: float | None = None


def register(app, radio, demo):
    coverage = radio.coverage
    if demo:
        for i in range(24):
            coverage.add(
                cell(-93.640 + i % 6 * WIDTH, 41.585 + i // 6 * HEIGHT),
                i % 4 != 3,
                [-4, -10, -18, -20][i % 4],
            )

    @app.get("/api/coverage")
    def read():
        return coverage.rows()

    @app.post("/api/coverage")
    def configure(m: Mode):
        try:
            coverage.set_mode(m.mode, m.lon, m.lat)
        except ValueError as exc:
            raise HTTPException(400, str(exc))
        return coverage.summary()
