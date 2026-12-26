"""Copies the owner's reviews and private map to their own phone. See docs/message-format/sync.md.

The phone does all the comparing. This side describes what it has and applies a list of changes.
The listener is separate from the dashboard, which stays on loopback.
"""

import base64
import hashlib
import hmac
import ipaddress
import json
import math
import re
import secrets
import socket
import struct
import sys
import threading
import time

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric.x25519 import (
    X25519PrivateKey,
    X25519PublicKey,
)
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from fastapi import HTTPException
from pydantic import BaseModel

from . import signing

MAGIC = b"DIASYNC1"
PREFIX = "DIS1:"
PORT = 4404
LARGEST = 8_000_000
WAIT = 15
CODE_SECONDS = 300
TRIES = 5
PRIVATE = [
    ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")
]
VERDICTS = {
    "Pending": None,
    "Accepted": "accepted",
    "Verified": "verified",
    "Declined": "declined",
}
STATUSES = {v: k for k, v in VERDICTS.items()}
UID = re.compile("[0-9a-f]{32}")


class Refused(Exception):
    """The other side isn't who it should be, or broke a rule. Say nothing and hang up."""


class HungUp(Refused):
    """The other side closed the connection."""


# Connection


def key_id(psk):
    return hashlib.sha256(MAGIC + b" id" + psk).digest()[:8]


def session(shared, psk, transcript):
    raw = HKDF(
        algorithm=hashes.SHA256(),
        length=160,
        salt=hashlib.sha256(transcript).digest(),
        info=MAGIC + b" keys",
    ).derive(shared + psk)
    return [raw[i : i + 32] for i in range(0, 160, 32)]


def tag(key, transcript):
    return hmac.new(key, transcript, hashlib.sha256).digest()


class Channel:
    """Encrypted frames, each direction with its own key and count."""

    def __init__(self, conn, sending, receiving):
        self.conn, self.sending, self.receiving = (
            conn,
            AESGCM(sending),
            AESGCM(receiving),
        )
        self.sent = self.received = 0

    def send(self, message):
        # Reading may have left only a moment on the clock.
        self.conn.settimeout(WAIT)
        self.conn.sendall(self.seal(json.dumps(message, ensure_ascii=False).encode()))

    def seal(self, plain):
        if len(plain) + 16 > LARGEST:
            raise Refused("Too much to sync.")
        nonce = struct.pack(">4xQ", self.sent)
        self.sent += 1
        box = self.sending.encrypt(nonce, plain, None)
        return struct.pack(">I", len(box)) + box

    def receive(self):
        size = struct.unpack(">I", exactly(self.conn, 4))[0]
        if not 16 <= size <= LARGEST:
            raise Refused("Wrong size.")
        nonce = struct.pack(">4xQ", self.received)
        self.received += 1
        try:
            message = json.loads(
                self.receiving.decrypt(nonce, exactly(self.conn, size), None)
            )
        except (InvalidTag, ValueError, RecursionError) as exc:
            raise Refused("Unreadable.") from exc
        if not isinstance(message, dict):
            raise Refused("Unreadable.")
        return message


def exactly(conn, size):
    """Read a whole piece within one deadline, so a slow sender can't hold the only place."""
    data, deadline = bytearray(), time.monotonic() + WAIT
    while len(data) < size:
        left = deadline - time.monotonic()
        if left <= 0:
            raise TimeoutError
        conn.settimeout(left)
        part = conn.recv(min(size - len(data), 65536))
        if not part:
            raise HungUp
        data += part
    return bytes(data)


# Values


def micro(degrees):
    return math.floor(degrees * 1_000_000 + 0.5)


def is_point(p):
    return (
        isinstance(p, list)
        and len(p) == 2
        and all(type(n) is int for n in p)
        and abs(p[0]) <= 90_000_000
        and abs(p[1]) <= 180_000_000
    )


def is_mark(m):
    if not (
        isinstance(m, dict)
        and isinstance(m.get("uid"), str)
        and UID.fullmatch(m["uid"])
        and isinstance(m.get("title"), str)
        and m["title"].strip()
        and isinstance(m.get("points"), list)
        and all(map(is_point, m["points"]))
    ):
        return False
    try:
        m["title"].encode()
    except UnicodeEncodeError:
        return False
    if m.get("kind") == "note":
        return len(m["points"]) == 1 and len(m["title"]) <= 500
    return (
        m.get("kind") == "line"
        and 2 <= len(m["points"]) <= 500
        and len({tuple(p) for p in m["points"]}) > 1
        and len(m["title"]) <= 100
    )


class Sync:
    def __init__(self, store):
        self.store, self.db, self.lock = store, store.db, store.lock
        with self.lock, self.db:
            self.db.execute("""create table if not exists private_map (
                id integer primary key autoincrement, kind text not null,
                title text not null, points text not null)""")
            columns = {r[1] for r in self.db.execute("pragma table_info(private_map)")}
            if "uid" not in columns:
                self.db.execute("alter table private_map add column uid text")
            self.db.execute(
                "create table if not exists sync (id integer primary key check(id=1), store text, counter integer, key blob, synced real)"
            )
            self.db.execute(
                "insert or ignore into sync values(1,?,0,null,null)",
                (secrets.token_hex(16),),
            )
        self.code = self.expires = None
        self.tries = 0
        self.listener = self.host = None
        self.problem = ""

    # What this station has

    def marks(self):
        for (rid,) in self.db.execute(
            "select id from private_map where uid is null"
        ).fetchall():
            self.db.execute(
                "update private_map set uid=? where id=?", (secrets.token_hex(16), rid)
            )
        return [
            dict(
                uid=r["uid"],
                kind=r["kind"],
                title=r["title"],
                points=[[micro(lat), micro(lon)] for lon, lat in json.loads(r["points"])],
            )
            for r in self.db.execute("select * from private_map order by id")
        ]

    def reports(self):
        keys = {}
        for rid, packet in self.db.execute("select rid,packet from transmissions"):
            keys.setdefault(rid, set()).add(packet)
        found = []
        for r in self.db.execute(
            "select * from entries where kind not in ('CHAT','SOS') and damaged is null order by id"
        ):
            known = keys.get(r["id"], set()) | {r["packet"]}
            known = sorted(k for k in known if k and re.fullmatch(r"\d+/\d+", k))
            if known:
                found.append(
                    dict(
                        id=r["id"],
                        keys=known,
                        text=hashlib.sha256(r["body"].encode()).hexdigest(),
                        **self.review(r),
                    )
                )
        return found

    @staticmethod
    def review(r):
        verdict = VERDICTS.get(r["status"])
        return dict(
            verdict=verdict,
            note=(r["review"] or "") if verdict in ("accepted", "verified") else "",
            moved=[micro(r["lat"]), micro(r["lon"])] if r["moved"] else None,
            keep=None if r["keep_until"] is None else int(r["keep_until"]),
        )

    def state(self):
        with self.lock, self.db:
            row = self.db.execute("select store,counter from sync").fetchone()
            reports, marks = self.reports(), self.marks()
        # New reports arriving from the radio don't count as a change. Decisions do.
        reviewed = [
            r
            for r in reports
            if r["verdict"] or r["moved"] or r["keep"] is not None
        ]
        digest = hashlib.sha256(
            json.dumps([row["counter"], reviewed, marks], sort_keys=True).encode()
        ).hexdigest()
        return dict(
            type="state",
            store=row["store"],
            counter=row["counter"],
            hash=digest,
            reports=reports,
            marks=marks,
        )

    # Changes from the phone

    def apply(self, m):
        """All of it, or none. Items this station can't hold are left out and named."""
        reviews, put, delete = (m.get(k) for k in ("reviews", "put", "delete"))
        if not all(isinstance(x, list) for x in (reviews, put, delete)):
            raise Refused("Not a list of changes.")
        with self.lock, self.db:
            if m.get("hash") != self.state()["hash"]:
                return dict(type="stale")
            skipped = []
            for r in reviews:
                if (
                    not isinstance(r, dict)
                    or type(r.get("id")) is not int
                    or not 0 < r["id"] < 1 << 63
                ):
                    raise Refused("Not a review.")
                if not self._review(r):
                    skipped.append(r["id"])
            for mark in put:
                if (
                    not isinstance(mark, dict)
                    or not isinstance(mark.get("uid"), str)
                    or not UID.fullmatch(mark["uid"])
                ):
                    raise Refused("Not a mark.")
                if not is_mark(mark):
                    skipped.append(mark["uid"])
                    continue
                points = json.dumps([[lon / 1e6, lat / 1e6] for lat, lon in mark["points"]])
                values = (mark["kind"], mark["title"], points, mark["uid"])
                if not self.db.execute(
                    "update private_map set kind=?,title=?,points=? where uid=?", values
                ).rowcount:
                    self.db.execute(
                        "insert into private_map(kind,title,points,uid) values(?,?,?,?)",
                        values,
                    )
            for uid in delete:
                if not isinstance(uid, str) or not UID.fullmatch(uid):
                    raise Refused("Not a mark.")
                self.db.execute("delete from private_map where uid=?", (uid,))
            self.db.execute("update sync set counter=counter+1,synced=?", (time.time(),))
            counter = self.db.execute("select counter from sync").fetchone()[0]
        return dict(type="applied", counter=counter, skipped=skipped)

    def _review(self, new):
        r = self.db.execute(
            "select * from entries where id=? and kind not in ('CHAT','SOS') and damaged is null",
            (new["id"],),
        ).fetchone()
        verdict, note, moved, keep = (
            new.get(k) for k in ("verdict", "note", "moved", "keep")
        )
        if (
            not r
            or hashlib.sha256(r["body"].encode()).hexdigest() != new.get("text")
            or not (verdict is None or isinstance(verdict, str))
            or verdict not in STATUSES
            or not isinstance(note, str)
            or len(note) > 200
            or not (keep is None or type(keep) is int and 0 <= keep < 1 << 40)
            or not (moved is None or is_point(moved))
        ):
            return False
        old = self.review(r)
        lat, lon = r["lat"], r["lon"]
        if moved != old["moved"]:
            if moved:
                lat, lon = moved[0] / 1e6, moved[1] / 1e6
                if not self.store.maps.contains(lon, lat):
                    return False
            else:
                lat, lon = r["received_lat"], r["received_lon"]
        if verdict == "verified" and lat is None:
            return False
        try:
            note.encode()
        except UnicodeEncodeError:
            return False
        if moved != old["moved"]:
            if moved and not r["moved"]:
                self.db.execute(
                    "update entries set received_lon=lon,received_lat=lat,received_note=note where id=?",
                    (r["id"],),
                )
            self.db.execute(
                "update entries set lon=?,lat=?,moved=?,note=case when ? then 'Manually placed' else received_note end where id=?",
                (lon, lat, int(bool(moved)), bool(moved), r["id"]),
            )
        if (verdict, note) != (old["verdict"], old["note"]):
            # A declined report can still hold the note from before. Leave it unless this changes.
            self.db.execute(
                "update entries set status=?,review=? where id=?",
                (STATUSES[verdict], note, r["id"]),
            )
        if keep != old["keep"]:
            self.db.execute(
                "update entries set keep_until=? where id=?", (keep, r["id"])
            )
        return True

    # Pairing and listening

    def start(self, host):
        self.stop()
        ip = ipaddress.ip_address(host)
        if not ip.is_loopback and not any(ip in n for n in PRIVATE):
            raise ValueError("Connect this computer to your own Wi-Fi first.")
        listener = socket.socket()
        if sys.platform != "win32":
            # Otherwise a quick off and on finds its own port still taken.
            listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            try:
                listener.bind((host, PORT))
            except OSError:
                listener.bind((host, 0))
            listener.listen(1)
            listener.settimeout(0.5)
        except OSError as exc:
            listener.close()
            raise ValueError("Sync couldn't open a connection.") from exc
        self.problem = ""
        self.host, self.listener = host, listener
        threading.Thread(target=self._listen, args=(listener,), daemon=True).start()

    def stop(self):
        listener, self.listener = self.listener, None
        self.code = self.host = None
        if listener:
            listener.close()

    def invite(self):
        if not self.listener:
            raise ValueError("Turn on sync first.")
        with self.lock:
            self.code, self.tries = secrets.token_bytes(32), 0
            self.expires = time.monotonic() + CODE_SECONDS
            secret = base64.urlsafe_b64encode(self.code).rstrip(b"=").decode()
            return f"{PREFIX}{self.host}:{self.listener.getsockname()[1]}:{secret}"

    def unpair(self):
        with self.lock, self.db:
            self.db.execute("update sync set key=null")
            self.code = None

    def info(self):
        listener = self.listener
        with self.lock:
            row = self.db.execute("select key,synced from sync").fetchone()
        waiting = self.code is not None and time.monotonic() < self.expires
        return dict(
            on=listener is not None,
            address=self.host or "",
            # A paired phone looks for the usual port, so another one needs a new code.
            moved=bool(listener) and listener.getsockname()[1] != PORT,
            paired=row["key"] is not None,
            synced=row["synced"],
            waiting=waiting,
            problem=self.problem,
        )

    def _listen(self, listener):
        while self.listener is listener:
            try:
                conn, (address, _) = listener.accept()
            except TimeoutError:
                continue
            except OSError:
                return
            with conn:
                ip = ipaddress.ip_address(address)
                if not ip.is_loopback and not any(ip in n for n in PRIVATE):
                    continue
                try:
                    self.serve(conn)
                    self.problem = ""
                except HungUp:
                    pass
                except Refused as exc:
                    self.problem = str(exc)
                except OSError:
                    pass
                except Exception:
                    # One bad visitor must not stop the owner's next sync.
                    self.problem = "Sync stopped because of an unexpected problem."

    def _psk(self, mode, wanted):
        with self.lock:
            if mode == 1:
                psk = self.db.execute("select key from sync").fetchone()[0]
            else:
                if self.code and time.monotonic() >= self.expires:
                    self.code = None
                psk = self.code
            if psk and hmac.compare_digest(key_id(psk), wanted):
                return psk
            if mode == 0 and self.code:
                self._wrong()
        raise Refused("A phone tried to connect with an old or wrong code.")

    def _wrong(self):
        self.tries += 1
        if self.tries >= TRIES:
            self.code = None

    def serve(self, conn, private=None):
        hello = exactly(conn, 49)
        mode = hello[8]
        if hello[:8] != MAGIC or mode > 1:
            raise Refused("Something other than a phone tried to connect.")
        psk = self._psk(mode, hello[9:17])
        private = private or X25519PrivateKey.generate()
        public = private.public_key().public_bytes_raw()
        transcript = hello + public
        try:
            shared = private.exchange(X25519PublicKey.from_public_bytes(hello[17:]))
        except ValueError as exc:
            raise Refused("A phone sent a bad key.") from exc
        to_desktop, to_phone, confirm_d, confirm_p, lasting = session(
            shared, psk, transcript
        )
        conn.settimeout(WAIT)
        conn.sendall(public + tag(confirm_d, transcript))
        if not hmac.compare_digest(exactly(conn, 32), tag(confirm_p, transcript)):
            with self.lock:
                if mode == 0 and self.code == psk:
                    self._wrong()
            raise Refused("A phone tried to connect with an old or wrong code.")
        if mode == 0:
            with self.lock, self.db:
                # Used once, even if two phones raced.
                if self.code != psk:
                    raise Refused("That code was already used.")
                self.code = None
                self.db.execute("update sync set key=?", (lasting,))
        channel = Channel(conn, to_phone, to_desktop)
        while True:
            m = channel.receive()
            kind = m.get("type")
            if kind == "get":
                channel.send(self.state())
            elif kind == "apply":
                channel.send(self.apply(m))
            elif kind == "unpair":
                self.unpair()
                channel.send(dict(type="unpaired"))
                return
            else:
                raise Refused("The phone asked for something unknown.")


class Action(BaseModel):
    action: str


def usable(host):
    if ipaddress.ip_address(host).is_loopback:
        raise ValueError("Connect this computer to your own Wi-Fi first.")
    return host


def register(app, sync, demo, address):
    @app.get("/api/sync")
    def info():
        return sync.info()

    @app.post("/api/sync")
    def change(m: Action):
        try:
            if m.action == "on":
                if demo:
                    raise ValueError("The demo has nothing of yours to sync.")
                sync.start(usable(address()))
            elif m.action == "off":
                sync.stop()
            elif m.action == "invite":
                # The code holds an address, and Wi-Fi may have given this computer another.
                if sync.listener and sync.host != usable(address()):
                    sync.start(address())
                code = sync.invite()
                return dict(code=code, image=signing.qr(code), seconds=CODE_SECONDS)
            elif m.action == "unpair":
                sync.unpair()
            else:
                raise ValueError("Unknown action.")
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return sync.info()
