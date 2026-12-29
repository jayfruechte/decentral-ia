from . import incidents, followups
import hashlib
import sqlite3
import threading
import time

from .protocol import interpret
from . import signing as sig
from .contacts import Contacts
from .maps import Maps
from .bitcoin import Relay
from .categories import Categories
from .sync import Sync
from .checks import Checks
from .layers import Layers
from .roles import Roles


class Store:
    def __init__(self, path):
        self.channel_label = ""
        self.lock = threading.RLock()
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        with self.db:
            self.db.execute("""create table if not exists entries (
                id integer primary key, created real, body text, kind text, location text,
                detail text, lon real, lat real, origin text, status text,
                packet text, delivery text)""")
            self.db.execute(
                "create table if not exists lifetimes (category text primary key,hours integer)"
            )
            self.db.execute(
                "create table if not exists apart (a integer,b integer,primary key(a,b))"
            )
            self.maps = Maps(self.db)
            self.contacts = Contacts(self.db)
            self.relay = Relay(self.db, self.lock)
            self.categories = Categories(self.db, self.lock)
            self.db.execute(
                "create table if not exists here_limits (id integer primary key check(id=1), seconds integer, meters integer)"
            )
            self.db.execute("insert or ignore into here_limits values(1,60,100)")
            self.limits = tuple(
                self.db.execute("select seconds,meters from here_limits").fetchone()
            )
            self.db.execute(
                "create table if not exists proofs (sender text, digest blob, frame blob, primary key(sender,digest))"
            )
            columns = {r["name"] for r in self.db.execute("pragma table_info(entries)")}
            for col, kind in [
                ("damaged", "blob"),
                ("signer", "text"),
                ("observed", "integer"),
                ("frame", "blob"),
                ("incident", "integer"),
                ("keep_until", "real"),
                ("phase", "integer default 0"),
                # When a weather alert ends. It goes first, and never after this.
                ("urgent", "real"),
            ]:
                if col not in columns:
                    self.db.execute(f"alter table entries add column {col} {kind}")
            if "source" not in columns:
                self.db.execute(
                    "alter table entries add column source text default 'Unsigned'"
                )
            if "note" not in columns:
                self.db.execute("alter table entries add column note text default ''")
            for col, kind in [
                ("review", "text default ''"),
                ("moved", "integer default 0"),
                ("received_lon", "real"),
                ("received_lat", "real"),
                ("received_note", "text"),
            ]:
                if col not in columns:
                    self.db.execute(f"alter table entries add column {col} {kind}")
            self.db.execute(
                "create index if not exists packet_lookup on entries(packet)"
            )
            self.db.execute(
                "update entries set delivery='Uncertain' where delivery='Sending'"
            )
            self.db.execute(
                "create table if not exists transmissions (rid integer, packet text, primary key(rid,packet))"
            )
            self.db.execute(
                "create index if not exists aliases_by_packet on transmissions(packet)"
            )
            self.sync = Sync(self)
            self.checks = Checks(self)
            self.layers = Layers(self)
            self.roles = Roles(self)
            # Packet IDs correlate replies on this connection only.
            self.db.execute(
                "create temp table awaiting (pid integer primary key, rid integer unique)"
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
            if current and current[0] != digest:
                return False
            self.channel_label = channel.settings.name
            self.roles.bind(channel.settings.psk)
            return True

    def add(
        self,
        text,
        origin="Local",
        packet=None,
        delivery="",
        now=None,
        *,
        radio_signed=False,
        signed=False,
        damaged=None,
        urgent=None,
    ):
        now = now or time.time()
        # A replacement glyph can cost three bytes for one damaged byte on air.
        # Keep the original bytes for deduplication. Never match a companion
        # against the repaired display string, even if it looks identical.
        if damaged is not None and (
            origin != "Mesh"
            or signed
            or delivery
            or damaged.decode("utf-8", "replace") != text
        ):
            raise ValueError("Expected received text.")
        if (
            not text.strip()
            or len(damaged if damaged is not None else text.encode()) > 233
        ):
            raise ValueError("Use between 1 and 233 bytes.")
        with self.lock, self.db:
            frame = None
            if signed:
                if self.contacts.key is None:
                    raise ValueError("Unlock your identity in Contacts first.")
                text, frame = sig.sign(self.contacts.key, text, int(now))
            suffix = sig.SUFFIX.search(text)
            parsed = interpret(
                text[: suffix.start()] if suffix else text, self.maps.areas()
            )
            next_id = None
            if packet and origin == "Mesh":
                prior = self.db.execute(
                    "select id,body from entries where packet=? and origin='File'",
                    (packet,),
                ).fetchone()
                if prior:
                    rid = prior["id"]
                    if text == prior["body"] and damaged is None:
                        self.db.execute(
                            """update entries set origin='Mesh',created=?,
                            source=case when signer is not null then source else ? end,
                            note=case when moved=1 then note else ? end where id=?""",
                            (
                                now,
                                "Radio-signed" if radio_signed else "Unsigned",
                                parsed.note,
                                rid,
                            ),
                        )
                        return rid
                    # A file may claim another transmission's ID. Never transfer a
                    # local verdict or group to different text heard over radio.
                    next_id = self.db.execute(
                        "select max(id)+1 from entries"
                    ).fetchone()[0]
                    self.db.execute("delete from apart where a=? or b=?", (rid, rid))
                    self.db.execute("delete from entries where id=?", (rid,))
            if (
                packet
                and suffix
                and (
                    prior := self.db.execute(
                        "select id from entries where origin!='File' and body=? and packet like ? and damaged is ?",
                        (text, packet.split("/")[0] + "/%", damaged),
                    ).fetchone()
                )
            ):
                self.db.execute(
                    "insert or ignore into transmissions values(?,?)",
                    (prior[0], packet),
                )
                return
            if (
                packet
                and self.db.execute(
                    "select 1 from entries where packet=? and body=? and damaged is ?",
                    (packet, text, damaged),
                ).fetchone()
            ):
                return
            rid = self.db.execute(
                """insert into entries(id,created,body,kind,location,detail,lon,lat,origin,status,packet,delivery,source,note,damaged)
                values(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
                (
                    next_id,
                    now,
                    text,
                    *parsed[:5],
                    origin,
                    "Pending",
                    packet,
                    delivery,
                    "Radio-signed" if radio_signed else "Unsigned",
                    parsed.note,
                    damaged,
                ),
            ).lastrowid

            if urgent is not None:
                self.db.execute(
                    "update entries set urgent=? where id=?", (urgent, rid)
                )
            if frame:
                self._attach(rid, text, frame)
            elif suffix and packet and damaged is None:
                row = self.db.execute(
                    "select frame from proofs where sender=? and digest=?",
                    (packet.split("/")[0], hashlib.sha256(text.encode()).digest()),
                ).fetchone()
                if row:
                    self._attach(rid, text, row[0])
            return rid

    def _attach(self, rid, text, frame):
        checked = sig.verify(frame)
        if sig.matches(text, checked):
            self.db.execute(
                "update entries set signer=?,observed=?,frame=?,source='App-signed' where id=? and signer is null",
                (checked[1].hex(), checked[2], frame, rid),
            )

    def companion(self, sender, frame):
        try:
            checked = sig.verify(frame)
        except ValueError:
            return
        with self.lock, self.db:
            self.db.execute(
                "insert or ignore into proofs values(?,?,?)",
                (str(sender), checked[-1], frame),
            )
            self.db.execute(
                "delete from proofs where rowid <= (select rowid from proofs order by rowid desc limit 1 offset 256)"
            )
            for row in self.db.execute(
                "select id,body from entries where packet like ? and signer is null and damaged is null and body like ?",
                (f"{sender}/%", f"% [D1:{checked[0]}]"),
            ):
                if sig.matches(row["body"], checked):
                    self._attach(row["id"], row["body"], frame)

    def set_limits(self, seconds, meters):
        if seconds not in (30, 60, 120, 300) or meters not in (50, 100, 250, 500):
            raise ValueError("Unsupported HERE limits")
        with self.lock, self.db:
            self.db.execute(
                "update here_limits set seconds=?,meters=?", (seconds, meters)
            )
            self.limits = (seconds, meters)

    def place_here(self, sender, lon, lat, measured, accuracy):

        # Transport ID associates short-lived position observations only.
        with self.lock, self.db:
            seconds, meters = self.limits
            if accuracy > meters or abs(time.time() - measured) > seconds:
                return
            self.db.execute(
                """update entries set lon=?,lat=?,note='Recent radio position'
                where location='HERE' and lon is null and origin='Mesh'
                and status in ('Pending','Accepted') and packet like ? and abs(created-?)<=?""",
                (lon, lat, f"{sender}/%", measured, seconds),
            )

    def lifetimes(self):
        with self.lock:
            return dict(self.db.execute("select category,hours from lifetimes"))

    def expiry(self, hours, category=None, rid=None):
        with self.lock, self.db:
            incidents.set_expiry(
                self.db, hours, category, rid, self.categories.tags()
            )

    def group(self, rid, action, other=None):
        with self.lock, self.db:
            incidents.link(self.db, self.entries(), rid, action, other)

    def entries(self, selected=None):
        with self.lock:
            own = self.db.execute("select card from identity").fetchone()
            own = own and sig.read_card(own[0])[0].hex()
            rows = [
                dict(r)
                for r in self.db.execute(
                    "select e.id,e.damaged is not null as damaged,incident,keep_until,created,body,kind,location,detail,lon,lat,origin,status,packet,delivery,source,note,review,moved,signer,observed,phase,c.name as callsign,c.revoked from entries e left join contacts c on e.signer=c.pk order by e.id desc"
                )
            ]
            for r in rows:
                # Anyone can make a key: only your own and unrevoked contacts' count.
                r["trusted"] = bool(
                    r["signer"]
                    and (
                        r["signer"] == own
                        or (r["callsign"] is not None and not r["revoked"])
                    )
                )
            followups.attach(
                rows, self.db.execute("select rid, packet from transmissions")
            )
            self.checks.attach(rows, own)
            self.roles.attach(rows, own)
            for r in rows:
                del r["damaged"]
            incidents.annotate(
                rows, self.lifetimes(), time.time(), own, self.categories.tags()
            )
            if selected is not None:
                for row in rows:
                    if row["id"] == selected:
                        row["suggestions"] = incidents.candidates(
                            self.db, rows, selected
                        )
                        break
            return rows

    def update(self, rid, action, lon=None, lat=None, note=""):
        with self.lock, self.db:
            r = self.db.execute("select * from entries where id=?", (rid,)).fetchone()
            if not r:
                raise ValueError("Unknown entry")
            if action in ("Cancel", "Retry") and r["delivery"] in (
                "Queued",
                "Approved",
                "Stale",
                "Uncertain",
                "Refused",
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
                and self.maps.contains(lon, lat)
            ):
                # What arrived is kept, so a moved pin can be put back.
                if not r["moved"]:
                    self.db.execute(
                        "update entries set received_lon=lon,received_lat=lat,received_note=note,moved=1 where id=?",
                        (rid,),
                    )
                self.db.execute(
                    "update entries set lon=?,lat=?,note='Manually placed' where id=?",
                    (lon, lat, rid),
                )
            elif action == "Unplace" and r["moved"]:
                # A verified report has to keep a location.
                self.db.execute(
                    "update entries set lon=received_lon,lat=received_lat,note=received_note,moved=0,"
                    "status=case when received_lat is null and status='Verified' then 'Pending' else status end where id=?",
                    (rid,),
                )
            elif (
                action in ("Verified", "Declined", "Pending", "Accepted")
                and (action != "Accepted" or r["status"] == "Pending")
                and r["kind"] not in ("CHAT", "SOS")
                and (action != "Verified" or r["lat"] is not None)
            ):
                self.db.execute("update entries set status=? where id=?", (action, rid))
                if action in ("Verified", "Accepted"):
                    self.db.execute(
                        "update entries set review=? where id=?",
                        (note.strip()[:200], rid),
                    )
                elif action == "Pending":
                    self.db.execute("update entries set review='' where id=?", (rid,))
            else:
                raise ValueError("Action unavailable")

    def end_session(self):
        with self.lock, self.db:
            self.db.execute("delete from awaiting")

    def settle(self, pid, result):
        with self.lock, self.db:
            r = self.db.execute(
                "select id,delivery,frame,phase from entries join awaiting on rid=id where pid=?",
                (pid,),
            ).fetchone()
            if not r:
                return
            self.db.execute("delete from awaiting where pid=?", (pid,))
            # Approved means a retry was requested but has not left yet.
            if r["delivery"] not in ("Uncertain", "Approved"):
                return
            companion = not result and r["frame"] is not None and not r["phase"]
            state = (
                "Refused" if result else ("Queued" if companion else "Handed to radio")
            )
            self.db.execute(
                "update entries set delivery=?,phase=? where id=?",
                (state, 1 if companion else r["phase"], r["id"]),
            )

    def dispatch(self, send, packet_ref=None):
        with self.lock, self.db:
            self.db.execute(
                "update entries set delivery='Stale' where delivery='Queued' and urgent is null and created<?",
                (time.time() - 900,),
            )
            self.db.execute(
                "update entries set delivery='Stale' where delivery in ('Queued','Approved') and urgent<?",
                (time.time(),),
            )
            r = self.db.execute(
                "select * from entries where delivery in ('Queued','Approved') order by urgent is null,kind='CHAT',phase,id limit 1"
            ).fetchone()
            if not r:
                return False
            self.db.execute("delete from awaiting where rid=?", (r["id"],))
            self.db.execute(
                "update entries set delivery='Sending' where id=?", (r["id"],)
            )
        state = "Uncertain"
        pending = None
        try:
            result = send(r["frame"] if r["phase"] else r["body"])
            if isinstance(result, tuple):
                state, pending = result
            elif result in ("Handed to radio", "Simulated"):
                state = "Queued" if r["frame"] and not r["phase"] else result
            elif result == "Refused":
                state = "Refused"
        finally:
            with self.lock, self.db:
                if packet_ref and not r["phase"] and state != "Refused":
                    packet = packet_ref()
                    if packet and (r["kind"] != "CHAT" or followups.parse(r["body"])):
                        self.db.execute(
                            "insert or ignore into transmissions values(?,?)",
                            (r["id"], packet),
                        )
                        self.db.execute(
                            "update entries set packet=coalesce(packet,?) where id=?",
                            (packet, r["id"]),
                        )
                if pending:
                    self.db.execute(
                        "insert or replace into awaiting values(?,?)",
                        (pending, r["id"]),
                    )
                self.db.execute(
                    "update entries set delivery=?,phase=? where id=?",
                    (state, 1 if state == "Queued" else r["phase"], r["id"]),
                )
        return True
