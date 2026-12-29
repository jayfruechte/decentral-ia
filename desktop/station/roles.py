"""What a group's organizer says each member does. See docs/message-format/member-roles.md.

Roles are labels on signed messages. They never change a review, a pin or a source count.
"""

import hashlib
import struct
import time

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from fastapi import HTTPException
from pydantic import BaseModel

from . import followups
from . import signing as sig
from .frames import FAILED, FrameQueue

BODY = struct.Struct(">4sBI16s32s32s")
MAGIC = b"DRL1"
REPORTS, FOLLOW_UPS, CHECKS = 1, 2, 4
KNOWN = REPORTS | FOLLOW_UPS | CHECKS
KEPT = 200  # Members kept for one organizer.


def channel_tag(key):
    return hashlib.sha256(b"Decentral IA channel v1\0" + key).digest()[:16]


def make(key, member, rights, tag, when):
    body = BODY.pack(MAGIC, rights, when, tag, member, sig.public(key))
    return body + key.sign(body)


def read(blob):
    """(rights, time, channel tag, member, organizer), or None."""
    if not isinstance(blob, bytes) or len(blob) != BODY.size + 64:
        return None
    magic, rights, when, tag, member, pk = BODY.unpack(blob[:-64])
    if magic != MAGIC or not when or member == pk:
        return None
    try:
        Ed25519PublicKey.from_public_bytes(pk).verify(blob[-64:], blob[:-64])
    except (InvalidSignature, ValueError):
        return None
    return rights & KNOWN, when, tag, member, pk


class Roles(FrameQueue):
    """One workspace holds one private channel, so rows don't name it."""

    table = "roles"

    def __init__(self, store):
        super().__init__(store)
        self.db.execute("""create table if not exists roles (pk text, member text, rights integer,
            time integer, heard real, frame blob, state text, primary key(pk,member))""")
        self.db.execute(
            "create table if not exists role_channel (id integer primary key check(id=1), tag blob, organizer text)"
        )
        self.db.execute("insert or ignore into role_channel values(1,null,null)")
        self._interrupted()

    def bind(self, key):
        """Called once the radio's channel is known to be this workspace's."""
        self.db.execute("update role_channel set tag=?", (channel_tag(key),))

    def _channel(self):
        return self.db.execute("select tag,organizer from role_channel").fetchone()

    def _contact(self, pk):
        return self.db.execute(
            "select name from contacts where pk=? and not revoked", (pk,)
        ).fetchone()

    # Receiving

    def receive(self, payload, now=None):
        found = read(payload)
        if not found:
            return
        rights, when, tag, member, pk = found
        member, pk = member.hex(), pk.hex()
        with self.lock, self.db:
            if tag != self._channel()["tag"]:
                return
            if pk != self.store.checks.own() and not self._contact(pk):
                return
            last = self.db.execute(
                "select * from roles where pk=? and member=?", (pk, member)
            ).fetchone()
            if last:
                if when < last["time"]:
                    return
                if when == last["time"]:
                    rights &= last["rights"]
                    if rights == last["rights"]:
                        return
            elif (
                self.db.execute("select count(*) from roles where pk=?", (pk,)).fetchone()[0]
                >= KEPT
            ):
                return
            self._forget(last)
            self.db.execute(
                "insert or replace into roles values(?,?,?,?,?,?,'')",
                (pk, member, rights, when, now or time.time(), payload),
            )

    # Choosing and sending

    def choose(self, pk):
        with self.lock, self.db:
            if pk is not None and pk != self.store.checks.own() and not self._contact(pk):
                raise ValueError("Choose yourself or a contact you haven't revoked.")
            self.db.execute("update role_channel set organizer=?", (pk,))

    def give(self, member, rights):
        with self.lock, self.db:
            key = self.store.contacts.key
            if key is None:
                raise ValueError("Unlock your identity first.")
            pk = sig.public(key).hex()
            tag, organizer = self._channel()
            if organizer != pk:
                raise ValueError("Choose yourself as the organizer first.")
            if tag is None:
                raise ValueError("Connect to the group's radio channel first.")
            if not 0 <= rights <= KNOWN:
                raise ValueError("Unknown role.")
            if member == pk or not self._contact(member):
                raise ValueError("Choose a contact you haven't revoked.")
            last = self.db.execute(
                "select * from roles where pk=? and member=?", (pk, member)
            ).fetchone()
            if last and last["state"] == "Sending":
                raise ValueError("It's being sent right now. Try again shortly.")
            if last and last["state"] == "Queued" and last["rights"] == rights:
                return
            if not rights:
                if not last:
                    raise ValueError("They have no role to take back.")
                if not last["heard"]:
                    # Nobody was told, so there's nothing to take back.
                    self.db.execute(
                        "delete from roles where pk=? and member=?", (pk, member)
                    )
                    return
            when = max(int(time.time()), last["time"] + 1 if last else 0)
            self._forget(last)
            self.db.execute(
                "insert or replace into roles values(?,?,?,?,?,?,'Queued')",
                (
                    pk,
                    member,
                    rights,
                    when,
                    last["heard"] if last else 0,
                    make(key, bytes.fromhex(member), rights, tag, when),
                ),
            )

    # Showing

    def info(self):
        with self.lock:
            tag, organizer = self._channel()
            rows = self.db.execute(
                """select member,rights,time,state,name,coalesce(revoked,0) as revoked from roles
                left join contacts c on c.pk=member where roles.pk=? order by name is null,name,member""",
                (organizer,),
            )
            return dict(
                channel=tag is not None,
                organizer=organizer,
                members=[
                    dict(r) | dict(unsure=r["state"] in FAILED)
                    for r in rows
                    if r["rights"] or r["state"]
                ],
            )

    def current(self, own):
        """(organizer key, name or None when it's you, {member: rights}), or None."""
        organizer = self._channel()["organizer"]
        if not organizer:
            return None
        contact = organizer != own and self._contact(organizer)
        if organizer != own and not contact:
            return None
        members = {
            r["member"]: r["rights"]
            for r in self.db.execute(
                """select member,rights from roles left join contacts c on c.pk=member
                where roles.pk=? and rights and not coalesce(revoked,0)""",
                (organizer,),
            )
        }
        return organizer, contact and contact["name"] or None, members

    def attach(self, rows, own):
        """Labels signed reports and follow-ups. Checks add their own."""
        found = self.current(own)
        if not found:
            return
        organizer, name, members = found
        for r in rows:
            if not r["signer"] or r["revoked"] or r["kind"] == "SOS":
                continue
            need = FOLLOW_UPS if followups.parse(r["body"]) else REPORTS
            if r["signer"] == organizer:
                r["role"] = dict(by=name, organizer=True)
            elif members.get(r["signer"], 0) & need:
                r["role"] = dict(by=name, organizer=False)


class Choose(BaseModel):
    pk: str | None


class Give(BaseModel):
    member: str
    rights: int


def register(app, roles, can_send):
    @app.get("/api/roles")
    def info():
        return roles.info()

    @app.post("/api/roles/organizer")
    def choose(m: Choose):
        try:
            roles.choose(m.pk)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return roles.info()

    @app.post("/api/roles")
    def give(m: Give):
        if not can_send:
            raise HTTPException(400, "No radio configured")
        try:
            roles.give(m.member, m.rights)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return roles.info()
