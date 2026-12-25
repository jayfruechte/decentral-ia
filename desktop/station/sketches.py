"""Map annotations stay outside the message and transmission tables."""

import json
import math
from typing import Literal

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field


class Sketch(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    kind: Literal["note", "line"]
    title: str = Field(max_length=500)
    points: list[tuple[float, float]] = Field(min_length=1, max_length=500)


def register(app, store):
    db = store.db
    with store.lock, db:
        db.execute("""create table if not exists private_map (
            id integer primary key autoincrement, kind text not null,
            title text not null, points text not null)""")

    @app.get("/api/sketches")
    def list_sketches():
        with store.lock:
            return [
                {**dict(r), "points": json.loads(r["points"])}
                for r in db.execute("select * from private_map order by id desc")
            ]

    @app.post("/api/sketches")
    def add(s: Sketch):
        title = s.title.strip()
        if not title or (s.kind == "line" and len(title) > 100):
            raise HTTPException(
                400, "Enter note text or a line name of up to 100 characters."
            )
        if s.kind == "note" and len(s.points) != 1:
            raise HTTPException(400, "Choose one point for your note.")
        if s.kind == "line" and len(set(s.points)) < 2:
            raise HTTPException(400, "Choose two distinct points.")
        if any(
            not (
                math.isfinite(x)
                and math.isfinite(y)
                and -180 <= x <= 180
                and -90 <= y <= 90
            )
            for x, y in s.points
        ):
            raise HTTPException(400, "Choose valid map points.")
        with store.lock, db:
            return db.execute(
                "insert into private_map(kind,title,points) values(?,?,?)",
                (s.kind, title, json.dumps(s.points)),
            ).lastrowid

    @app.post("/api/sketches/{sid}")
    def edit(sid: int, change: Edit):
        with store.lock, db:
            row = db.execute(
                "select kind from private_map where id=?", (sid,)
            ).fetchone()
            if not row:
                raise HTTPException(404, "This item no longer exists.")
            if change.action == "delete":
                result = db.execute(
                    "delete from private_map where id=? and title=?",
                    (sid, change.original),
                )
            else:
                title = change.title.strip()
                if not title or (row["kind"] == "line" and len(title) > 100):
                    raise HTTPException(400, "Enter a valid name or note.")
                result = db.execute(
                    "update private_map set title=? where id=? and title=?",
                    (title, sid, change.original),
                )
            if not result.rowcount:
                raise HTTPException(409, "This item changed in another window.")
        return True


class Edit(BaseModel):
    model_config = ConfigDict(extra="forbid")
    action: Literal["delete", "rename"]
    original: str = Field(max_length=500)
    title: str = Field(default="", max_length=500)
