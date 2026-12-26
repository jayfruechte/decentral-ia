"""Unencrypted DIA report exchange for one local channel workspace."""

import base64
import json
import time

from fastapi import HTTPException, Request

from . import followups, signing
from .protocol import interpret

FORMAT = "decentral-ia-reports"
LIMIT = 5_000_000


def whole(n, low, high):
    return type(n) in (int, float) and low <= n <= high and int(n) == n


def read(raw):
    if len(raw) > LIMIT:
        raise ValueError("Reports files are limited to 5 MB.")
    try:
        data = json.loads(raw.decode("utf8"))
        if not (
            isinstance(data, dict)
            and data.get("format") == FORMAT
            and whole(data.get("version"), 1, 1)
            and isinstance(data.get("messages"), list)
            and len(data["messages"]) <= 5000
        ):
            raise ValueError
        channel = data.get("channel")
        label = channel[:40] if isinstance(channel, str) else ""
        label.encode()
        return label, data["messages"]
    except (ValueError, RecursionError):
        raise ValueError(
            "Expected a version 1 .diareports file with at most 5,000 messages."
        )


def proof(text, value):
    if isinstance(value, str) and len(value) == 204:
        try:
            frame = base64.b64decode(value, validate=True)
            if signing.matches(text, signing.verify(frame)):
                return frame
        except ValueError:
            pass


def valid(m):
    if not isinstance(m, dict) or not all(
        whole(m.get(k), 1, 0xFFFFFFFF) for k in ("from", "packet")
    ):
        return False
    try:
        return (
            whole(m.get("heard"), 1700000000, 999999999999)
            and isinstance(m.get("text"), str)
            and 1 <= len(m["text"].encode()) <= 233
        )
    except UnicodeError:
        return False


def receive(store, raw, commit=False):
    label, messages = read(raw)
    result = dict(channel=label, added=0, alreadyHere=0, skipped=0, signed=0)
    now = time.time()
    seen = set()
    with store.lock, store.db as db:
        areas = store.maps.areas()
        for m in messages:
            if not valid(m):
                result["skipped"] += 1
                continue
            text = m["text"]
            reading = interpret(signing.SUFFIX.sub("", text), areas)
            if reading.kind == "CHAT" and not followups.parse(text):
                result["skipped"] += 1
                continue
            packet = f"{int(m['from'])}/{int(m['packet'])}"
            frame = proof(text, m.get("companion"))
            prior = db.execute(
                """select id,body,damaged,origin from entries where packet=?
                or id in (select rid from transmissions where packet=?)""",
                (packet, packet),
            ).fetchall()
            if prior or packet in seen:
                result["alreadyHere"] += 1
                if commit and frame:
                    for r in prior:
                        if (
                            r["body"] == text
                            and r["damaged"] is None
                            and r["origin"] != "You"
                        ):
                            store._attach(r["id"], text, frame)
                continue
            seen.add(packet)
            result["added"] += 1
            if frame:
                result["signed"] += 1
            if not commit:
                continue
            note = (
                "File contains no sender position. Review location."
                if reading.location == "HERE"
                else reading.note
            )
            rid = db.execute(
                """insert into entries(created,body,kind,location,detail,lon,lat,origin,status,packet,delivery,source,note)
                values(?,?,?,?,?,?,?,'File','Pending',?,'','Unsigned',?)""",
                (min(m["heard"], now), text, *reading[:5], packet, note),
            ).lastrowid
            if frame:
                store._attach(rid, text, frame)
    return result


def export(store, hours, label):
    if hours not in (6, 24, 72, 168):
        raise ValueError("Select a sharing window.")
    now = int(time.time())
    messages = []
    with store.lock:
        rows = store.db.execute(
            """select packet,created,body,frame,kind from entries
            where created>=? and status!='Declined' and damaged is null and packet is not null
            and (origin!='File' or frame is not null)
            and (origin!='You' or delivery in ('Handed to radio','Simulated','Uncertain'))
            order by created desc,id desc""",
            (now - hours * 3600,),
        )
        for packet, created, text, frame, kind in rows:
            if kind == "CHAT" and not followups.parse(text):
                continue
            if not followups.reference(packet):
                continue
            sender, pid = map(int, packet.split("/"))
            if not sender or not pid:
                continue
            item = {"from": sender, "packet": pid, "text": text, "heard": int(created)}
            if frame:
                item["companion"] = base64.b64encode(frame).decode()
            messages.append(item)
            if len(messages) == 5000:
                break
    return dict(
        format=FORMAT, version=1, channel=label[:40], made=now, messages=messages
    )


def register(app, store, channel):
    @app.get("/api/reports-file")
    def share(hours: int):
        try:
            return export(store, hours, store.channel_label or f"Channel {channel}")
        except ValueError as exc:
            raise HTTPException(400, str(exc))

    @app.post("/api/reports-file")
    async def load(request: Request, confirm: bool = False):
        from starlette.concurrency import run_in_threadpool

        data = bytearray()
        async for chunk in request.stream():
            if len(data) + len(chunk) > LIMIT:
                raise HTTPException(413, "Reports files are limited to 5 MB.")
            data.extend(chunk)
        try:
            return await run_in_threadpool(receive, store, data, confirm)
        except ValueError as exc:
            raise HTTPException(400, str(exc))
