import hashlib
import sqlite3
import threading
import time

from .protocol import interpret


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
            columns = {r["name"] for r in self.db.execute("pragma table_info(entries)")}
            if "source" not in columns:
                self.db.execute(
                    "alter table entries add column source text default 'Unsigned'"
                )
            if "note" not in columns:
                self.db.execute("alter table entries add column note text default ''")
            self.db.execute(
                "create index if not exists packet_lookup on entries(packet)"
            )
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

    def add(
        self,
        text,
        origin="Local",
        packet=None,
        delivery="",
        now=None,
        *,
        radio_signed=False,
    ):
        now = now or time.time()
        if not text.strip() or len(text.encode()) > 233:
            raise ValueError("Use between 1 and 233 bytes.")
        parsed = interpret(text)
        with self.lock, self.db:
            if (
                packet
                and self.db.execute(
                    "select 1 from entries where packet=? and body=?",
                    (packet, text),
                ).fetchone()
            ):
                return
            return self.db.execute(
                """insert into entries(created,body,kind,location,detail,lon,lat,origin,status,packet,delivery,source,note)
                values(?,?,?,?,?,?,?,?,?,?,?,?,?)""",
                (
                    now,
                    text,
                    *parsed[:5],
                    origin,
                    "Pending",
                    packet,
                    delivery,
                    "Radio-signed" if radio_signed else "Unsigned",
                    parsed.note,
                ),
            ).lastrowid

    def place_here(self, sender, lon, lat, measured):
        # Transport ID associates short-lived position observations only.
        with self.lock, self.db:
            self.db.execute(
                """update entries set lon=?,lat=?,note='Recent radio position'
                where location='HERE' and lon is null and origin='Mesh'
                and status='Pending' and packet like ? and abs(created-?)<=60""",
                (lon, lat, f"{sender}/%", measured),
            )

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
                    "update entries set lon=?,lat=?,note='Manually placed' where id=?",
                    (lon, lat, rid),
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
            columns = {r["name"] for r in self.db.execute("pragma table_info(entries)")}
            if "source" not in columns:
                self.db.execute(
                    "alter table entries add column source text default 'Unsigned'"
                )
            if "note" not in columns:
                self.db.execute("alter table entries add column note text default ''")
            self.db.execute(
                "create index if not exists packet_lookup on entries(packet)"
            )
            self.db.execute(
                "update entries set delivery='Stale' where delivery='Queued' and created<?",
                (time.time() - 900,),
            )
            r = self.db.execute(
                "select * from entries where delivery in ('Queued','Approved') order by kind='CHAT',id limit 1"
            ).fetchone()
            if not r:
                return False
            columns = {r["name"] for r in self.db.execute("pragma table_info(entries)")}
            if "source" not in columns:
                self.db.execute(
                    "alter table entries add column source text default 'Unsigned'"
                )
            if "note" not in columns:
                self.db.execute("alter table entries add column note text default ''")
            self.db.execute(
                "create index if not exists packet_lookup on entries(packet)"
            )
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
