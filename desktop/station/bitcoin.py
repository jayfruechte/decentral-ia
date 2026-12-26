"""Carries Bitcoin transactions a wallet has already signed. See docs/message-format/bitcoin-relay.md.

Never asks for, makes or holds a key, never signs or changes a transaction, and never submits one.
"""

import hashlib
import re
import time

from fastapi import HTTPException
from pydantic import BaseModel, Field

MAGIC = b"DBT1"
HEADER = 15
PART = 152
MAX_PARTS = 16
MAX_BYTES = PART * MAX_PARTS
NETWORKS = ("Bitcoin", "Testnet", "Signet", "Regtest")
UNFINISHED = 20
UNFINISHED_AGE = 24 * 3600
KEPT = 50
STALE = 900
DAMAGED = "This transaction is incomplete or damaged."


def sha(data):
    return hashlib.sha256(data).digest()


class Reader:
    def __init__(self, data):
        self.data, self.at = data, 0

    def take(self, count):
        if count > len(self.data) - self.at:
            raise ValueError(DAMAGED)
        self.at += count
        return self.data[self.at - count : self.at]

    def count(self):
        first = self.take(1)[0]
        if first < 253:
            return first
        return int.from_bytes(self.take({253: 2, 254: 4, 255: 8}[first]), "little")


class Transaction:
    """Read only far enough to show what it is and refuse what plainly isn't one."""

    def __init__(self, raw):
        if len(raw) > MAX_BYTES:
            raise ValueError(
                f"Too big to send by radio: {len(raw)} of {MAX_BYTES} bytes."
            )
        r = Reader(raw)
        version = r.take(4)
        witness = raw[4:6] == b"\0\1"
        if witness:
            r.take(2)
        start = r.at
        # Every input and output takes at least a byte, so a huge count runs out of data early.
        signed = []
        for _ in range(r.count()):
            r.take(36)
            signed.append(bool(r.take(r.count())))
            r.take(4)
        outputs = []
        for _ in range(r.count()):
            amount = int.from_bytes(r.take(8), "little")
            if amount > 2_100_000_000_000_000:
                raise ValueError(DAMAGED)
            outputs.append((amount, r.take(r.count())))
        end = r.at
        if witness:
            for i in range(len(signed)):
                items = r.count()
                for _ in range(items):
                    r.take(r.count())
                signed[i] = signed[i] or items > 0
        lock_time = r.take(4)
        if r.at != len(raw) or not signed or not outputs:
            raise ValueError(DAMAGED)
        if not all(signed):
            raise ValueError(
                "This transaction isn't signed. Sign it in your wallet first."
            )
        self.raw, self.outputs = raw, outputs
        self.txid = sha(sha(version + raw[start:end] + lock_time))[::-1].hex()
        self.transfer = sha(raw)[:8]

    @classmethod
    def from_hex(cls, text):
        text = "".join(text.split())
        if text.lower().startswith("70736274ff") or text.startswith("cHNidP"):
            raise ValueError(
                "This is an unfinished transaction (PSBT). Finish signing it in your wallet, "
                "then copy the final transaction."
            )
        if not re.fullmatch("([0-9a-fA-F]{2})+", text):
            raise ValueError(
                "That isn't a transaction. Copy the signed transaction from your wallet as hex."
            )
        return cls(bytes.fromhex(text))

    def facts(self, network):
        return dict(
            txid=self.txid,
            network=network,
            parts=-(-len(self.raw) // PART),
            outputs=[
                dict(
                    amount=f"{n // 100_000_000}.{n % 100_000_000:08d} BTC",
                    address=address(script, network),
                )
                for n, script in self.outputs
            ],
        )


def address(s, network):
    """Where the money goes, written the way a wallet writes it. None for a script with no usual address."""
    main = network == 0
    if len(s) == 25 and s[:3] == b"\x76\xa9\x14" and s[23:] == b"\x88\xac":
        return base58(bytes([0 if main else 111]) + s[3:23])
    if len(s) == 23 and s[:2] == b"\xa9\x14" and s[22] == 0x87:
        return base58(bytes([5 if main else 196]) + s[2:22])
    prefix = ("bc", "tb", "tb", "bcrt")[network]
    if len(s) in (22, 34) and s[0] == 0 and s[1] == len(s) - 2:
        return bech32(prefix, 0, s[2:])
    if len(s) == 34 and s[:2] == b"\x51\x20":
        return bech32(prefix, 1, s[2:])


def base58(payload):
    data = payload + sha(sha(payload))[:4]
    n, text = int.from_bytes(data, "big"), ""
    while n:
        n, digit = divmod(n, 58)
        text = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"[digit] + text
    return "1" * (len(data) - len(data.lstrip(b"\0"))) + text


def bech32(prefix, version, program):
    # Pad the right with zero bits to whole groups of five.
    groups = -(-len(program) * 8 // 5)
    n = int.from_bytes(program, "big") << (groups * 5 - len(program) * 8)
    words = [version] + [n >> 5 * i & 31 for i in reversed(range(groups))]
    codes = prefix.encode()
    check = 1
    for value in [c >> 5 for c in codes] + [0] + [c & 31 for c in codes] + words + [0] * 6:
        top = check >> 25
        check = (check & 0x1FFFFFF) << 5 ^ value
        for i, g in enumerate(
            (0x3B6A57B2, 0x26508E6D, 0x1EA119FA, 0x3D4233DD, 0x2A1462B3)
        ):
            if top >> i & 1:
                check ^= g
    check ^= 1 if version == 0 else 0x2BC830A3
    words += [check >> 5 * i & 31 for i in reversed(range(6))]
    return prefix + "1" + "".join("qpzry9x8gf2tvdw0s3jn54khce6mua7l"[w] for w in words)


def split(tx, network):
    pieces = [tx.raw[i : i + PART] for i in range(0, len(tx.raw), PART)]
    return [
        MAGIC + bytes([network, i, len(pieces)]) + tx.transfer + piece
        for i, piece in enumerate(pieces)
    ]


def read_frame(b):
    """Network, part, count, transfer and data, or None."""
    if not isinstance(b, (bytes, bytearray)) or b[:4] != MAGIC:
        return None
    if not HEADER < len(b) <= HEADER + PART:
        return None
    network, part, count = b[4:7]
    if network > 3 or not 1 <= count <= MAX_PARTS or part >= count:
        return None
    if part < count - 1 and len(b) != HEADER + PART:
        return None
    return network, part, count, bytes(b[7:15]), bytes(b[15:])


class Relay:
    """One workspace holds one private channel, so the channel isn't stored."""

    def __init__(self, db, lock):
        self.db, self.lock = db, lock
        self.awaiting = {}
        db.execute("""create table if not exists relays (id integer primary key autoincrement,
            sender integer not null,network integer,transfer blob,raw blob,created real,
            unique(sender,network,transfer))""")
        db.execute("""create table if not exists relay_parts (sender integer,network integer,transfer blob,
            count integer,part integer,data blob,heard real,primary key(sender,network,transfer,count,part))""")
        db.execute("""create table if not exists relay_sends (id integer primary key autoincrement,
            relay integer,part integer,frame blob,state text,created real,unique(relay,part))""")
        db.execute("update relay_sends set state='Uncertain' where state='Sending'")

    # Receiving

    def receive(self, sender, payload, now=None):
        frame = read_frame(payload)
        if not frame:
            return
        network, part, count, transfer, data = frame
        now = now or time.time()
        key = (sender, network, transfer)
        group = "sender=? and network=? and transfer=? and count=?"
        with self.lock, self.db as db:
            db.execute("delete from relay_parts where heard<?", (now - UNFINISHED_AGE,))
            if db.execute(
                "select 1 from relays where sender=? and network=? and transfer=?", key
            ).fetchone():
                return
            same = db.execute(
                f"select data from relay_parts where {group} and part=?",
                (*key, count, part),
            ).fetchone()
            if same:
                # Two versions of one part: neither can be believed.
                if same[0] != data:
                    db.execute(f"delete from relay_parts where {group}", (*key, count))
                return
            db.execute(
                "insert into relay_parts values(?,?,?,?,?,?,?)",
                (*key, count, part, data, now),
            )
            parts = [
                r[0]
                for r in db.execute(
                    f"select data from relay_parts where {group} order by part",
                    (*key, count),
                )
            ]
            if len(parts) == count:
                db.execute(f"delete from relay_parts where {group}", (*key, count))
                try:
                    tx = Transaction(b"".join(parts))
                except ValueError:
                    return
                if tx.transfer != transfer:
                    return
                db.execute(
                    "insert into relays(sender,network,transfer,raw,created) values(?,?,?,?,?)",
                    (*key, tx.raw, now),
                )
                db.execute(
                    """delete from relays where sender!=0 and id not in
                    (select id from relays where sender!=0 order by id desc limit ?)""",
                    (KEPT,),
                )
                return
            for old in db.execute(
                """select sender,network,transfer,count from relay_parts group by 1,2,3,4
                order by max(heard) desc,max(rowid) desc limit -1 offset ?""",
                (UNFINISHED,),
            ).fetchall():
                db.execute(f"delete from relay_parts where {group}", tuple(old))

    # Sending. Sender 0 is this station.

    def queue(self, tx, network, parts=None):
        now = time.time()
        frames = split(tx, network)
        if parts is not None and not all(0 <= p < len(frames) for p in parts):
            raise ValueError("There is no such part.")
        with self.lock, self.db as db:
            key = (0, network, tx.transfer)
            db.execute(
                "insert or ignore into relays(sender,network,transfer,raw,created) values(?,?,?,?,?)",
                (*key, tx.raw, now),
            )
            (rid,) = db.execute(
                "select id from relays where sender=? and network=? and transfer=?", key
            ).fetchone()
            for i, frame in enumerate(frames):
                if parts is None or i in parts:
                    # One already waiting or leaving isn't sent twice.
                    db.execute(
                        """insert into relay_sends(relay,part,frame,state,created) values(?,?,?,'Queued',?)
                        on conflict(relay,part) do update set state='Queued',created=excluded.created
                        where state not in ('Queued','Sending')""",
                        (rid, i, frame, now),
                    )
                    self.awaiting = {
                        k: v for k, v in self.awaiting.items() if v != (rid, i)
                    }
            return rid

    def resend(self, rid, parts=None):
        with self.lock:
            row = self._mine(rid)
            return self.queue(Transaction(row["raw"]), row["network"], parts)

    def _mine(self, rid):
        row = self.db.execute(
            "select * from relays where id=? and sender=0", (rid,)
        ).fetchone()
        if not row:
            raise ValueError("Unknown transaction.")
        return row

    def cancel(self, rid):
        with self.lock, self.db as db:
            self._mine(rid)
            db.execute(
                "update relay_sends set state='Canceled' where relay=? and state in ('Queued','Stale')",
                (rid,),
            )

    def delete(self, rid):
        with self.lock, self.db as db:
            if db.execute(
                "select 1 from relay_sends where relay=? and state='Sending'", (rid,)
            ).fetchone():
                raise ValueError("A part is being sent right now. Try again shortly.")
            db.execute("delete from relay_sends where relay=?", (rid,))
            db.execute("delete from relays where id=?", (rid,))

    def dispatch(self, send):
        """Sends one waiting part. Called only when no report, signature, follow-up or chat is waiting."""
        with self.lock, self.db as db:
            db.execute(
                "update relay_sends set state='Stale' where state='Queued' and created<?",
                (time.time() - STALE,),
            )
            row = db.execute(
                "select * from relay_sends where state='Queued' order by created,relay,part limit 1"
            ).fetchone()
            if not row:
                return False
            db.execute(
                "update relay_sends set state='Sending' where id=?", (row["id"],)
            )
        state, pending = "Uncertain", None
        try:
            result = send(row["frame"])
            if isinstance(result, tuple):
                state, pending = result
            elif result in ("Handed to radio", "Simulated", "Refused"):
                state = result
        finally:
            with self.lock, self.db as db:
                db.execute(
                    "update relay_sends set state=? where id=?", (state, row["id"])
                )
                if pending:
                    self.awaiting[pending] = (row["relay"], row["part"])
        return True

    def settle(self, pid, result):
        with self.lock, self.db as db:
            part = self.awaiting.pop(pid, None)
            if part:
                db.execute(
                    "update relay_sends set state=? where relay=? and part=? and state='Uncertain'",
                    ("Refused" if result else "Handed to radio", *part),
                )

    def end_session(self):
        with self.lock:
            self.awaiting.clear()

    # Showing

    def counts(self):
        with self.lock:
            return dict(
                received=self.db.execute(
                    "select count(*) from relays where sender!=0"
                ).fetchone()[0],
                waiting=self.db.execute(
                    "select count(*) from relay_sends where state in ('Queued','Sending')"
                ).fetchone()[0],
            )

    def listing(self):
        with self.lock:
            sends = {}
            for r in self.db.execute(
                "select relay,part,state from relay_sends order by part"
            ):
                sends.setdefault(r["relay"], {})[r["part"]] = r["state"]
            relays = []
            for r in self.db.execute("select * from relays order by id desc"):
                item = Transaction(r["raw"]).facts(r["network"])
                states = sends.get(r["id"], {})
                item.update(
                    id=r["id"],
                    mine=r["sender"] == 0,
                    sender=f"!{r['sender']:08x}" if r["sender"] else "",
                    created=r["created"],
                    hex=r["raw"].hex(),
                    states=[states.get(i, "Not queued") for i in range(item["parts"])]
                    if r["sender"] == 0
                    else [],
                )
                relays.append(item)
            arriving = {}
            for r in self.db.execute(
                "select * from relay_parts where heard>=? order by heard desc,part",
                (time.time() - UNFINISHED_AGE,),
            ):
                key = r["sender"], r["network"], r["transfer"], r["count"]
                arriving.setdefault(key, []).append(r["part"])
            return dict(
                relays=relays,
                arriving=[
                    dict(
                        key=f"{s}/{n}/{t.hex()}/{c}",
                        sender=f"!{s:08x}",
                        count=c,
                        have=len(have),
                        # Counting from one, as people do.
                        missing=[i + 1 for i in range(c) if i not in have],
                    )
                    for (s, n, t, c), have in arriving.items()
                ],
            )


class Draft(BaseModel):
    hex: str = Field(max_length=20_000)
    network: int = Field(ge=0, le=3)
    # What the person was shown before they agreed. Empty only checks it.
    confirm: str = ""


class Action(BaseModel):
    action: str
    parts: list[int] | None = None


def register(app, relay, can_send):
    @app.get("/api/bitcoin")
    def listing():
        return relay.listing()

    @app.post("/api/bitcoin")
    def draft(m: Draft):
        try:
            tx = Transaction.from_hex(m.hex)
            facts = tx.facts(m.network)
            if m.confirm:
                if m.confirm != tx.txid:
                    raise ValueError("The transaction changed. Check it again.")
                if not can_send:
                    raise ValueError("No radio configured.")
                facts["id"] = relay.queue(tx, m.network)
            return facts
        except ValueError as exc:
            raise HTTPException(400, str(exc))

    @app.post("/api/bitcoin/{rid}")
    def change(rid: int, m: Action):
        try:
            if m.action == "send":
                if not can_send:
                    raise ValueError("No radio configured.")
                relay.resend(rid, m.parts)
            elif m.action == "cancel":
                relay.cancel(rid)
            elif m.action == "delete":
                relay.delete(rid)
            else:
                raise ValueError("Unknown action.")
        except ValueError as exc:
            raise HTTPException(400, str(exc))
        return True
