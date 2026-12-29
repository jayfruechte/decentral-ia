"""Known antennas: radios a public node map lists, anywhere in the world.

Downloaded only when the owner asks, whole, so the request doesn't say which area they care
about. Kept in this workspace. Never sent, synced, put in a file or treated as a radio on
this mesh. The same rules are in site/src/nodes.js.
"""

import json
import math
import unicodedata
from datetime import datetime, timezone

from fastapi import HTTPException
from starlette.concurrency import run_in_threadpool

SOURCE = "meshmap.net"
FEED = "https://meshmap.net/nodes.json"
LARGEST = 80_000_000
MOST = 100_000
# These follow a person, or asked not to be listed.
PERSONAL = {"TRACKER", "TAK", "TAK_TRACKER", "CLIENT_HIDDEN", "LOST_AND_FOUND"}
RELAYS = {"ROUTER", "ROUTER_CLIENT", "ROUTER_LATE", "REPEATER"}


def fetch():
    import requests

    with requests.get(
        FEED, headers={"User-Agent": "decentral-ia-desktop"}, timeout=30, stream=True
    ) as answer:
        answer.raise_for_status()
        data = bytearray()
        for part in answer.iter_content(1 << 16):
            data += part
            if len(data) > LARGEST:
                raise ValueError("Too large")
    return json.loads(data)


def _number(v):
    return type(v) in (int, float) and math.isfinite(v)


def _text(v, most):
    if not isinstance(v, str):
        return ""
    kept = "".join(c for c in v if unicodedata.category(c) not in ("Cc", "Cf", "Cs"))
    return kept.strip()[:most].strip()


def read(nodes):
    """Anything that can't be read is left out."""
    if not isinstance(nodes, dict):
        raise ValueError("Not a list of radios")
    found = []
    for key, n in nodes.items():
        if len(found) >= MOST:
            break
        if not (key.isascii() and key.isdigit() and 0 < int(key[:12]) < 2**32):
            continue
        if not isinstance(n, dict) or n.get("role") in PERSONAL:
            continue
        lat, lon = n.get("latitude"), n.get("longitude")
        if not _number(lat) or not _number(lon) or lat == lon == 0:
            continue
        lat, lon = lat / 1e7, lon / 1e7
        if abs(lat) > 90 or abs(lon) > 180:
            continue
        bits, seen = n.get("precision"), n.get("seenBy")
        heard = [t for t in seen.values() if _number(t)] if isinstance(seen, dict) else []
        number = int(key)
        found.append(
            dict(
                id=number,
                name=_text(n.get("longName"), 40) or f"Radio !{number:08x}",
                short=_text(n.get("shortName"), 4),
                lat=lat,
                lon=lon,
                within=max(0.1, round(2 ** (32 - bits) * 111320 / 2e7, 1))
                if type(bits) is int and 1 <= bits <= 32
                else None,
                relay=n.get("role") in RELAYS,
                heard=int(max(heard)) if heard and max(heard) > 0 else None,
            )
        )
    if not found:
        raise ValueError("Empty list")
    return found


def register(app, store, get=None):
    with store.lock, store.db:
        store.db.execute(
            "create table if not exists known_antennas(one integer primary key check(one=1),list text)"
        )

    @app.get("/api/known")
    def listing():
        with store.lock:
            row = store.db.execute("select list from known_antennas").fetchone()
        return json.loads(row[0]) if row else None

    @app.post("/api/known")
    async def download():
        def work():
            # Looked up here so tests can stand in for the internet.
            antennas = read((get or fetch)())
            date = f"{datetime.now(timezone.utc):%Y-%m-%dT%H:%M:%SZ}"
            text = json.dumps(dict(source=SOURCE, date=date, antennas=antennas))
            with store.lock, store.db:
                store.db.execute("replace into known_antennas values(1,?)", (text,))
            return dict(count=len(antennas))

        try:
            return await run_in_threadpool(work)
        except Exception:
            raise HTTPException(
                502, f"Couldn't get the list from {SOURCE}. Nothing here changed."
            )

    @app.post("/api/known/remove")
    def remove():
        with store.lock, store.db:
            store.db.execute("delete from known_antennas")
        return True
