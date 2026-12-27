"""Chosen drawings handed to other people as one signed file. See docs/message-format/shared-layers.md.

Layers from others stay in their own table. They never mix with the private map, sync or reports.
"""

import base64
import binascii
import json
import secrets
import time

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from fastapi import HTTPException, Request
from pydantic import BaseModel, ConfigDict, Field

from . import signing
from .sync import UID, is_mark

FORMAT = "decentral-ia-layer"
DOMAIN = b"Decentral IA layer v1\0"
LIMIT = 2_000_000
ITEMS = 200
POINTS = 20_000
KEPT = 50


def seal(key, layer, revision, name, items):
    """The whole file, as bytes."""
    content = json.dumps(
        dict(layer=layer, revision=revision, name=name, items=items),
        ensure_ascii=False,
        separators=(",", ":"),
    ).encode()
    check(json.loads(content))

    def b64(raw):
        return base64.b64encode(raw).decode()

    return json.dumps(
        dict(
            format=FORMAT,
            version=1,
            key=b64(signing.public(key)),
            content=b64(content),
            signature=b64(key.sign(DOMAIN + content)),
        )
    ).encode()


def text(v, most):
    if not isinstance(v, str) or not v.strip() or len(v) > most:
        raise ValueError
    v.encode()
    return v


def check(c):
    """The content's own rules. Raises ValueError."""
    if not (
        isinstance(c, dict)
        and isinstance(c.get("layer"), str)
        and UID.fullmatch(c["layer"])
        and type(c.get("revision")) is int
        and 1_700_000_000 <= c["revision"] <= 99_999_999_999
        and isinstance(c.get("items"), list)
        and 1 <= len(c["items"]) <= ITEMS
    ):
        raise ValueError
    text(c.get("name"), 60)
    # Same rules as a mark in sync, which also has an ID.
    if not all(isinstance(m, dict) and is_mark(m | {"uid": "0" * 32}) for m in c["items"]):
        raise ValueError
    if sum(len(m["points"]) for m in c["items"]) > POINTS:
        raise ValueError
    return dict(
        layer=c["layer"],
        revision=c["revision"],
        name=c["name"],
        items=[{k: m[k] for k in ("kind", "title", "points")} for m in c["items"]],
    )


def open_file(raw):
    """(public key, exact content bytes, content). Raises ValueError with something to show."""
    if len(raw) > LIMIT:
        raise ValueError("Layer files are limited to 2 MB.")
    try:
        top = json.loads(bytes(raw).decode("utf8"))
        if not isinstance(top, dict) or top.get("format") != FORMAT:
            raise ValueError
        version = top.get("version")
        if type(version) is not int:
            raise ValueError
    except (ValueError, RecursionError):
        raise ValueError("This isn't a layer file, or it's damaged.") from None
    if version != 1:
        raise ValueError("This file was made by a newer version of the app.")
    try:
        pk, content, signature = (
            base64.b64decode(top[k], validate=True) for k in ("key", "content", "signature")
        )
        Ed25519PublicKey.from_public_bytes(pk).verify(signature, DOMAIN + content)
    except (KeyError, TypeError, ValueError, binascii.Error, InvalidSignature):
        raise ValueError(
            "This file was changed or damaged after it was made. Ask for it again."
        ) from None
    try:
        return pk, content, check(json.loads(content.decode("utf8")))
    except (ValueError, RecursionError):
        raise ValueError("This layer breaks the format's rules, so it can't be used.") from None


class Layers:
    def __init__(self, store):
        self.store, self.db, self.lock = store, store.db, store.lock
        self.db.execute("""create table if not exists layers (pk text, layer text, revision integer,
            content blob, added real, hidden integer default 0, primary key(pk,layer))""")
        # Ones this station's owner shares. `marks` are private map uids, which never leave.
        self.db.execute("""create table if not exists my_layers (layer text primary key, name text,
            marks text, pk text, revision integer default 0, content blob)""")

    # From others

    def signer(self, pk):
        """Worked out each time, because contacts change."""
        row = self.db.execute("select name,revoked from contacts where pk=?", (pk,)).fetchone()
        return dict(
            pk=pk,
            signer=row["name"] if row else None,
            revoked=bool(row and row["revoked"]),
            mine=pk == self.own(),
        )

    def own(self):
        card = self.db.execute("select card from identity").fetchone()
        return card and signing.read_card(card[0])[0].hex()

    def listing(self):
        with self.lock:
            rows = self.db.execute("select * from layers order by added desc,rowid desc").fetchall()
            return [
                dict(
                    json.loads(r["content"]),
                    **self.signer(r["pk"]),
                    hidden=bool(r["hidden"]),
                )
                for r in rows
            ]

    def receive(self, raw, commit=False, replace=False):
        pk, content, layer = open_file(raw)
        with self.lock, self.db:
            who = self.signer(pk.hex())
            old = self.db.execute(
                "select revision,content from layers where pk=? and layer=?", (pk.hex(), layer["layer"])
            ).fetchone()
            if who["mine"]:
                state = "yours"
            elif not old:
                state = "new"
            elif old["content"] == content:
                state = "same"
            elif old["revision"] == layer["revision"]:
                state = "differs"
            else:
                state = "update" if old["revision"] < layer["revision"] else "older"
            result = dict(layer, **who, state=state)
            if commit and (state in ("new", "update") or (state == "differs" and replace)):
                if state == "new" and self.db.execute("select count(*) from layers").fetchone()[0] >= KEPT:
                    raise ValueError(f"You have {KEPT} shared layers. Remove one first.")
                self.db.execute(
                    """insert into layers(pk,layer,revision,content,added) values(?,?,?,?,?)
                    on conflict(pk,layer) do update set revision=excluded.revision,
                    content=excluded.content,added=excluded.added""",
                    (pk.hex(), layer["layer"], layer["revision"], content, time.time()),
                )
                result["saved"] = True
            return result

    def change(self, pk, layer, action):
        with self.lock, self.db:
            if action == "remove":
                self.db.execute("delete from layers where pk=? and layer=?", (pk, layer))
            else:
                self.db.execute(
                    "update layers set hidden=? where pk=? and layer=?", (action == "hide", pk, layer)
                )

    # To others

    def mine(self):
        """Layers the owner made, and everything on the private map they could pick from."""
        with self.lock, self.db:
            marks = self.store.sync.marks()
            have = {m["uid"] for m in marks}
            made = [
                dict(
                    layer=r["layer"],
                    name=r["name"],
                    marks=[u for u in json.loads(r["marks"]) if u in have],
                    made=r["revision"],
                )
                for r in self.db.execute("select * from my_layers order by rowid desc")
            ]
            return dict(
                layers=made,
                marks=marks,
                unlocked=self.store.contacts.key is not None,
                identity=self.own() is not None,
            )

    def make(self, layer, name, uids):
        """Remembers what was picked and returns the file. The same picks give the same file."""
        with self.lock, self.db:
            key = self.store.contacts.key
            if key is None:
                raise ValueError("Unlock your identity in Contacts first.")
            name = name.strip()
            if not name or len(name) > 60:
                raise ValueError("Enter a name of up to 60 characters.")
            by_id = {m["uid"]: m for m in self.store.sync.marks()}
            if not uids or any(u not in by_id for u in uids):
                raise ValueError("Pick at least one drawing. One you picked may have been deleted.")
            items = [
                {k: by_id[u][k] for k in ("kind", "title", "points")} for u in dict.fromkeys(uids)
            ]
            if len(items) > ITEMS or sum(len(m["points"]) for m in items) > POINTS:
                raise ValueError("That's too much for one layer. Pick fewer drawings.")
            pk = signing.public(key).hex()
            old = self.db.execute("select * from my_layers where layer=?", (layer,)).fetchone()
            if layer and not old:
                raise ValueError("This layer no longer exists.")
            layer = layer or secrets.token_hex(16)
            revision = old["revision"] if old else 0
            before = json.loads(old["content"]) if old and old["content"] else None
            if not (before and old["pk"] == pk and before["name"] == name and before["items"] == items):
                revision = max(int(time.time()), revision + 1)
            try:
                raw = seal(key, layer, revision, name, items)
                pk_, content, _ = open_file(raw)
            except ValueError as exc:
                raise ValueError("One of these drawings can't be shared.") from exc
            self.db.execute(
                "insert or replace into my_layers values(?,?,?,?,?,?)",
                (layer, name, json.dumps(list(dict.fromkeys(uids))), pk, revision, content),
            )
            return raw, layer

    def forget(self, layer):
        with self.lock, self.db:
            self.db.execute("delete from my_layers where layer=?", (layer,))


class Change(BaseModel):
    model_config = ConfigDict(extra="forbid")
    pk: str
    layer: str
    action: str = Field(pattern="^(hide|show|remove)$")


class Make(BaseModel):
    model_config = ConfigDict(extra="forbid")
    layer: str = ""
    name: str = Field(max_length=200)
    marks: list[str] = Field(max_length=ITEMS)


class Forget(BaseModel):
    model_config = ConfigDict(extra="forbid")
    layer: str


def register(app, layers):
    def refusing(work, *args):
        try:
            return work(*args)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc

    @app.get("/api/layers")
    def listing():
        return layers.listing()

    @app.post("/api/layers")
    def change(m: Change):
        layers.change(m.pk, m.layer, m.action)
        return True

    @app.post("/api/layers/file")
    async def receive(request: Request, confirm: bool = False, replace: bool = False):
        from starlette.concurrency import run_in_threadpool

        data = bytearray()
        async for chunk in request.stream():
            if len(data) + len(chunk) > LIMIT:
                raise HTTPException(413, "Layer files are limited to 2 MB.")
            data.extend(chunk)
        return await run_in_threadpool(refusing, layers.receive, data, confirm, replace)

    @app.get("/api/layers/mine")
    def mine():
        return layers.mine()

    @app.post("/api/layers/mine")
    def make(m: Make):
        raw, layer = refusing(layers.make, m.layer, m.name, m.marks)
        return dict(file=raw.decode(), layer=layer)

    @app.post("/api/layers/forget")
    def forget(m: Forget):
        layers.forget(m.layer)
        return True
