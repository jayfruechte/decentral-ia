"""Tells the group "I checked this report myself". See docs/message-format/shared-checks.md.

It never changes a review, a pin or a source count, here or anywhere else.
"""

import hashlib
import struct
import time

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from fastapi import HTTPException
from pydantic import BaseModel

from . import signing as sig
from .weather import read_message

BODY = struct.Struct(">4sBIII32s32s")
MAGIC = b"DCK1"
KEPT = 500
STALE = 900


def digest(text):
    return hashlib.sha256(text.encode()).digest()


def make(key, text, packet, checked, when):
    """`packet` is "radio/number", needed only when the text has no report ID."""
    node, number = (0, 0) if sig.SUFFIX.search(text) else map(int, packet.split("/"))
    body = BODY.pack(
        MAGIC, checked, when, node, number, digest(text), sig.public(key)
    )
    return body + key.sign(body)


def read(blob):
    """(checked, time, radio, packet number, text digest, public key), or None."""
    if not isinstance(blob, bytes) or len(blob) != BODY.size + 64:
        return None
    magic, checked, when, node, number, text, pk = BODY.unpack(blob[:-64])
    if magic != MAGIC or checked > 1 or not when or bool(node) != bool(number):
        return None
    try:
        Ed25519PublicKey.from_public_bytes(pk).verify(blob[-64:], blob[:-64])
    except (InvalidSignature, ValueError):
        return None
    return checked, when, node, number, text, pk


def subject(text, packet):
    """What a check of this report names: (radio, packet number, text digest), or None."""
    if sig.SUFFIX.search(text):
        return 0, 0, digest(text)
    try:
        node, number = map(int, (packet or "").split("/"))
    except ValueError:
        return None
    if not (0 < node < 1 << 32 and 0 < number < 1 << 32):
        return None
    return node, number, digest(text)


def allowed(row):
    """Whether a check can be about this message at all."""
    return row["kind"] not in ("CHAT", "SOS") and not read_message(
        row["body"], row["created"], checked=False
    )


class Checks:
    """One workspace holds one private channel, so the channel isn't stored."""

    def __init__(self, store):
        self.store, self.db, self.lock = store, store.db, store.lock
        self.awaiting = {}
        self.db.execute("""create table if not exists checks (pk text, node integer, number integer,
            digest blob, checked integer, time integer, heard real, frame blob, state text,
            primary key(pk,node,number,digest))""")
        self.db.execute("update checks set state='Uncertain' where state='Sending'")

    # Receiving

    def receive(self, payload, now=None):
        found = read(payload)
        if not found:
            return
        checked, when, node, number, text, pk = found
        with self.lock, self.db:
            self.db.execute(
                """insert into checks values(?,?,?,?,?,?,?,?,'')
                on conflict(pk,node,number,digest) do update set checked=excluded.checked,
                time=excluded.time,heard=excluded.heard,frame=excluded.frame,state=''
                where excluded.time>time or (excluded.time=time and excluded.checked<checked)""",
                (pk.hex(), node, number, text, checked, when, now or time.time(), payload),
            )
            # The oldest from unknown keys go first, so strangers can't push out contacts.
            self.db.execute(
                """delete from checks where rowid in (select k.rowid from checks k
                left join contacts c on c.pk=k.pk where k.pk is not ? order by
                c.pk is not null and not c.revoked desc,k.heard desc,k.rowid desc limit -1 offset ?)""",
                (self.own(), KEPT),
            )

    def own(self):
        card = self.db.execute("select card from identity").fetchone()
        return card and sig.read_card(card[0])[0].hex()

    # Sending

    def share(self, rid, checked):
        with self.lock, self.db:
            key = self.store.contacts.key
            if key is None:
                raise ValueError("Unlock your identity in Contacts first.")
            row = self.db.execute(
                "select * from entries where id=?", (rid,)
            ).fetchone()
            about = row and row["damaged"] is None and subject(row["body"], row["packet"])
            if not about or not allowed(row):
                raise ValueError("This message can't be shared as checked.")
            pk = sig.public(key).hex()
            if row["origin"] == "You" or row["signer"] == pk:
                raise ValueError("This is your own report.")
            if checked and row["status"] != "Verified":
                raise ValueError("Mark it verified first.")
            last = self.db.execute(
                "select * from checks where pk=? and node=? and number=? and digest=?",
                (pk, *about),
            ).fetchone()
            retry = last and last["state"] in ("Stale", "Uncertain", "Refused")
            if not checked and not (last and (last["checked"] or retry)):
                raise ValueError("You haven't shared this one.")
            if last and last["state"] == "Sending":
                raise ValueError("It's being sent right now. Try again shortly.")
            if last and checked and last["checked"] and last["state"] == "Queued":
                return
            if (
                not checked
                and last["state"] in ("Queued", "Stale", "Refused")
                and not last["heard"]
            ):
                # Nobody was told, so there's nothing to take back.
                self.db.execute("delete from checks where frame=?", (last["frame"],))
                return
            now = time.time()
            when = max(int(now), last["time"] + 1 if last else 0)
            frame = make(key, row["body"], row["packet"], checked, when)
            self._forget(last)
            # `heard` stays 0 until the radio may have sent one.
            self.db.execute(
                "insert or replace into checks values(?,?,?,?,?,?,?,?,'Queued')",
                (pk, *about, checked, when, last["heard"] if last else 0, frame),
            )

    def _forget(self, row):
        if row:
            self.awaiting = {k: v for k, v in self.awaiting.items() if v != row["frame"]}

    def dispatch(self, send):
        """Sends one. Called only when no report, signature, follow-up or chat is waiting."""
        with self.lock, self.db:
            self.db.execute(
                "update checks set state='Stale' where state='Queued' and time<?",
                (time.time() - STALE,),
            )
            row = self.db.execute(
                "select * from checks where state='Queued' order by time,rowid limit 1"
            ).fetchone()
            if not row:
                return False
            self.db.execute(
                "update checks set state='Sending' where frame=?", (row["frame"],)
            )
        state, pending = "Uncertain", None
        try:
            result = send(row["frame"])
            if isinstance(result, tuple):
                state, pending = result
            elif result in ("Handed to radio", "Simulated", "Refused"):
                state = result
        finally:
            with self.lock, self.db:
                self._finish(row["frame"], state)
                if pending:
                    self.awaiting[pending] = row["frame"]
        return True

    def _finish(self, frame, state):
        self.db.execute(
            "update checks set state=?,heard=case when ?='Refused' then heard else ? end where frame=?",
            (state, state, time.time(), frame),
        )

    def settle(self, pid, result):
        with self.lock, self.db:
            frame = self.awaiting.pop(pid, None)
            if frame:
                self._finish(frame, "Refused" if result else "Handed to radio")

    def end_session(self):
        with self.lock:
            self.awaiting.clear()

    # Showing

    def attach(self, rows, own):
        """Adds what others said, and what this station shared, to each report."""
        about = {}
        for c in self.db.execute(
            "select k.*,c.name,c.revoked from checks k left join contacts c on c.pk=k.pk order by c.name,k.heard"
        ):
            about.setdefault((c["node"], c["number"], c["digest"]), []).append(c)
        for r in rows:
            if not about and r["status"] != "Verified":
                continue
            if r["damaged"] or not allowed(r):
                continue
            key = subject(r["body"], r["packet"])
            if not key:
                continue
            mine = r["origin"] == "You" or (own and r["signer"] == own)
            names, unknown = [], 0
            for c in about.get(key, ()):
                if c["pk"] == own:
                    if not mine:
                        r["shared"] = dict(checked=bool(c["checked"]), state=c["state"])
                elif c["checked"] and c["pk"] != r["signer"] and not c["revoked"]:
                    if c["name"] is None:
                        unknown += 1
                    else:
                        names.append(c["name"])
            if names or unknown:
                r["checkedBy"] = dict(contacts=names, unknown=unknown)
            if not mine and r["status"] == "Verified":
                r["shareable"] = True


class Share(BaseModel):
    checked: bool


def register(app, checks, can_send):
    @app.post("/api/entries/{rid}/check")
    def share(rid: int, m: Share):
        if not can_send:
            raise HTTPException(400, "No radio configured")
        try:
            checks.share(rid, m.checked)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return True
