"""Local map decisions. Never change received text or queued packets."""

import time
from .protocol import TAGS

HOURS = (0, 1, 3, 6, 12, 24, 72, 168)


def set_expiry(db, hours, category, rid):
    if hours is not None and hours not in HOURS:
        raise ValueError("Invalid report duration.")
    if rid is not None:
        end = time.time() + hours * 3600 if hours else hours
        if (
            category
            or not db.execute(
                "update entries set keep_until=? where id=? and kind not in ('CHAT','SOS')",
                (end, rid),
            ).rowcount
        ):
            raise ValueError("Choose an ordinary report.")
    elif category in (TAGS - {"SOS"}) | {"ALL", "OTHER"}:
        if hours is None:
            db.execute("delete from lifetimes where category=?", (category,))
        else:
            db.execute(
                "insert or replace into lifetimes values (?,?)", (category, hours)
            )
    else:
        raise ValueError("Invalid category.")


def annotate(rows, policy, now):
    for r in rows:
        if r["kind"] in ("CHAT", "SOS"):
            continue
        category = r["kind"] if r["kind"] in TAGS else "OTHER"
        hours = policy.get(category, policy.get("ALL", 0))
        end = r["keep_until"]
        if end is None and hours:
            end = r["created"] + hours * 3600
        r["expires"] = end or None
        r["expired"] = bool(end and end < now)
