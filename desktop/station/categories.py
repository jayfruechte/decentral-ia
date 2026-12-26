"""Categories the owner named. See docs/message-format/custom-categories.md.

They change how a tag looks here, never which messages are reports.
"""

import re
import unicodedata

from fastapi import HTTPException
from pydantic import BaseModel

from . import signing
from .protocol import ALIASES, TAGS

PREFIX = "DIC1:"
LIMIT = 12
ICONS = (
    "pin food garden tree pet tool people building school book heart star flag eye "
    "phone bike bus trash snow"
).split()
COLORS = "gray green teal blue purple pink brown orange".split()
RESERVED = TAGS | set(ALIASES) | {"CHAT", "ALL", "OTHER", "HERE", "NOLOC"}


def check(tag, icon, color, name):
    """A tidied category, or ValueError saying why it can't be used."""
    if not re.fullmatch("[A-Za-z][A-Za-z0-9]{1,11}", tag):
        raise ValueError(
            "The tag needs 2 to 12 letters or digits, A to Z, starting with a letter."
        )
    tag = tag.upper()
    if tag in RESERVED:
        raise ValueError(f"#{tag} is already used.")
    if (
        any(
            c in "|;"
            or unicodedata.category(c) in ("Cc", "Cf", "Cs", "Zl", "Zp")
            or (unicodedata.category(c) == "Zs" and c != " ")
            for c in name
        )
        or name != name.strip(" ")
        or not 1 <= len(name.encode()) <= 40
    ):
        raise ValueError(
            "The name needs 1 to 40 plain characters, without | or ;. "
            "Accents and emoji count as more than one."
        )
    return dict(
        tag=tag,
        icon=icon if icon in ICONS else "pin",
        color=color if color in COLORS else "gray",
        name=name,
    )


def read(code):
    code = code.strip()
    try:
        if not code.startswith(PREFIX):
            raise ValueError
        entries = [e.split("|") for e in code[len(PREFIX) :].split(";")]
        if len(entries) > LIMIT or any(len(e) != 4 for e in entries):
            raise ValueError
        found = [check(*e) for e in entries]
        if len({c["tag"] for c in found}) != len(found):
            raise ValueError
        return found
    except ValueError:
        raise ValueError(
            "That isn't a category code, or part of it is missing."
        ) from None


def write(categories):
    return PREFIX + ";".join(
        "|".join(c[k] for k in ("tag", "icon", "color", "name")) for c in categories
    )


class Categories:
    def __init__(self, db, lock):
        self.db, self.lock = db, lock
        with self.lock, self.db:
            self.db.execute(
                "create table if not exists categories "
                "(id integer primary key, tag text unique, icon text, color text, name text)"
            )

    def listing(self):
        with self.lock:
            return [
                dict(r)
                for r in self.db.execute(
                    "select tag,icon,color,name from categories order by id"
                )
            ]

    def tags(self):
        return {c["tag"] for c in self.listing()}

    def merge(self, incoming, replacing=()):
        """Adds the new ones. A tag already here keeps the owner's version unless it's in `replacing`."""
        with self.lock, self.db:
            mine = self.tags()
            if len(mine | {c["tag"] for c in incoming}) > LIMIT:
                raise ValueError(
                    f"You can have up to {LIMIT} categories. Delete one first."
                )
            for c in incoming:
                if c["tag"] not in mine:
                    self.db.execute(
                        "insert into categories(tag,icon,color,name) values(:tag,:icon,:color,:name)",
                        c,
                    )
                elif c["tag"] in replacing:
                    self.db.execute(
                        "update categories set icon=:icon,color=:color,name=:name where tag=:tag",
                        c,
                    )

    def delete(self, tag):
        """Its time on the map goes too, so adding it again can't quietly hide reports."""
        with self.lock, self.db:
            self.db.execute("delete from categories where tag=?", (tag,))
            self.db.execute("delete from lifetimes where category=?", (tag,))


class Action(BaseModel):
    action: str
    tag: str = ""
    name: str = ""
    icon: str = "pin"
    color: str = "gray"
    isNew: bool = False
    code: str = ""
    replacing: list[str] = []


def register(app, categories):
    @app.get("/api/categories")
    def share():
        code = write(categories.listing())
        return dict(code=code, image=signing.qr(code))

    @app.post("/api/categories")
    def change(m: Action):
        try:
            if m.action == "save":
                ready = check(m.tag.strip("# "), m.icon, m.color, m.name.strip())
                if m.isNew and ready["tag"] in categories.tags():
                    raise ValueError(f"#{ready['tag']} is already used.")
                categories.merge([ready], [ready["tag"]])
            elif m.action == "delete":
                categories.delete(m.tag)
            elif m.action == "read":
                return read(m.code)
            elif m.action == "import":
                categories.merge(read(m.code), m.replacing)
            else:
                raise ValueError("Unknown action.")
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return True
