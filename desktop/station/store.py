import gzip
import hashlib
import json
import re
import sqlite3
import threading
import time
from pathlib import Path

from .streets import normalize

ROOT = Path(__file__).resolve().parents[1]
STREETS = json.load(gzip.open(ROOT / "data/junctions.json.gz"))
CATEGORIES = set(
    "FIRE ROAD ROADBLOCK POWER FLOOD WEATHER MEDICAL HAZARD WATER SHELTER SUPPLY COMMS INFO SOS".split()
)
COORD = re.compile(r"^(-?\d{1,3}(?:\.\d+)?),\s*(-?\d{1,3}(?:\.\d+)?)(?:\s|$)")


def locate(value):
    match = COORD.match(value)
    if match:
        lat, lon = map(float, match.groups())
        if 41.46 <= lat <= 41.78 and -93.89 <= lon <= -93.38:
            return lon, lat
    if "&" in value:
        a, b = value.split("&", 1)
        hits = STREETS.get("&".join(sorted([normalize(a), normalize(b)])), [])

        def canonical(s):
            return re.sub(
                r"\b(ave|st|rd|blvd|dr)\b",
                lambda m: dict(
                    ave="avenue", st="street", rd="road", blvd="boulevard", dr="drive"
                )[m[0]],
                s.lower().strip().rstrip("."),
            )

        exact = [
            p
            for p in hits
            if sorted(map(canonical, p[2:])) == sorted(map(canonical, (a, b)))
        ]
        matches = exact or hits
        if len(matches) == 1:
            return tuple(matches[0][:2])
    return None, None


def parse(text):
    match = re.match(r"^#([A-Za-z][A-Za-z0-9_-]{0,23})(?:\s+|$)(.*)", text, re.S)
    if not match:
        return "CHAT", "", text, None, None
    category, body = match.groups()
    category = category.upper()
    if (
        category not in CATEGORIES
        and not COORD.match(body)
        and "&" not in body
        and " | " not in body
    ):
        return "CHAT", "", text, None, None
    location, _, detail = body.partition(" | ")
    coords = COORD.match(location)
    if coords:
        detail = " ".join(filter(None, [location[coords.end() :], detail]))
        location = coords[0].strip()
    return category, location, detail, *locate(location)


class Store:
    def __init__(self, path):
        self.lock = threading.RLock()
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        with self.db:
            self.db.execute("""create table if not exists entries (
                id integer primary key, created real, body text, kind text, location text,
                detail text, lon real, lat real, origin text, status text,
                packet text, delivery text)""")
            self.db.execute(
                "update entries set delivery='Uncertain' where delivery='Sending'"
            )

    def bind(self, channel):
        digest = hashlib.sha256(
            channel.settings.psk + channel.settings.name.encode()
        ).hexdigest()
        with self.lock, self.db:
            self.db.execute("create table if not exists binding (digest text)")
            current = self.db.execute("select digest from binding").fetchone()
            if not current:
                self.db.execute("insert into binding values (?)", (digest,))
            return not current or current[0] == digest

    def add(self, text, origin="Local", packet=None, delivery="", now=None):
        text = text.strip()
        now = now or time.time()
        if not text or len(text.encode()) > 233:
            raise ValueError("Use between 1 and 233 bytes.")
        parsed = parse(text)
        with self.lock, self.db:
            if (
                packet
                and self.db.execute(
                    "select 1 from entries where packet=? and body=? and created>?",
                    (packet, text, now - 600),
                ).fetchone()
            ):
                return
            return self.db.execute(
                "insert into entries values(null,?,?,?,?,?,?,?,?,?,?,?)",
                (now, text, *parsed, origin, "Pending", packet, delivery),
            ).lastrowid

    def entries(self):
        with self.lock:
            return [
                dict(r)
                for r in self.db.execute("select * from entries order by id desc")
            ]

    def update(self, rid, action, lon=None, lat=None):
        with self.lock, self.db:
            r = self.db.execute("select * from entries where id=?", (rid,)).fetchone()
            if not r:
                raise ValueError("Unknown entry")
            if action in ("Cancel", "Retry") and r["delivery"] in (
                "Queued",
                "Approved",
                "Stale",
                "Uncertain",
            ):
                self.db.execute(
                    "update entries set delivery=? where id=?",
                    ("Canceled" if action == "Cancel" else "Approved", rid),
                )
            elif (
                action == "Place"
                and r["kind"] != "CHAT"
                and lon is not None
                and lat is not None
                and -93.89 <= lon <= -93.38
                and 41.46 <= lat <= 41.78
            ):
                self.db.execute(
                    "update entries set lon=?,lat=? where id=?", (lon, lat, rid)
                )
            elif (
                action in ("Verified", "Declined", "Pending")
                and r["kind"] not in ("CHAT", "SOS")
                and (action != "Verified" or r["lat"] is not None)
            ):
                self.db.execute("update entries set status=? where id=?", (action, rid))
            else:
                raise ValueError("Action unavailable")

    def dispatch(self, send):
        with self.lock, self.db:
            self.db.execute(
                "update entries set delivery='Stale' where delivery='Queued' and created<?",
                (time.time() - 900,),
            )
            r = self.db.execute(
                "select * from entries where delivery in ('Queued','Approved') order by kind='CHAT',id limit 1"
            ).fetchone()
            if not r:
                return False
            self.db.execute(
                "update entries set delivery='Sending' where id=?", (r["id"],)
            )
        state = "Uncertain"
        try:
            send(r["body"])
            state = "Handed to radio"
        finally:
            with self.lock, self.db:
                self.db.execute(
                    "update entries set delivery=? where id=?", (state, r["id"])
                )
        return True
