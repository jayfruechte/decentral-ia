"""Local map decisions. Never change received text or queued packets."""

import time
from .protocol import TAGS, distance

HOURS = (0, 1, 3, 6, 12, 24, 72, 168)


def set_expiry(db, hours, category, rid, custom=()):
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
    elif category in (TAGS - {"SOS"}) | {"ALL", "OTHER", *custom}:
        if hours is None:
            db.execute("delete from lifetimes where category=?", (category,))
        else:
            db.execute(
                "insert or replace into lifetimes values (?,?)", (category, hours)
            )
    else:
        raise ValueError("Invalid category.")


def sources(group, own):
    """Count local evidence within a group. Radio numbers only deduplicate packets."""
    contacts, others, revoked = set(), set(), set()
    radios, with_key = set(), set()
    mine = False
    unidentified = 0
    for row in group:
        key = row["signer"]
        radio = row["packet"].partition("/")[0] if row["packet"] else None
        if row["origin"] == "File":
            if not key:
                continue
            radio = None
        if key:
            if radio:
                with_key.add(radio)
            if row["revoked"]:
                revoked.add(key)
            elif key == own:
                mine = True
            elif row["callsign"] is not None:
                contacts.add(key)
            else:
                others.add(key)
        elif row["origin"] == "You":
            mine = True
        elif radio:
            radios.add(radio)
        else:
            unidentified += 1
    return dict(
        mine=mine,
        contacts=len(contacts),
        other=len(others),
        radios=len(radios - with_key),
        revoked=len(revoked),
        unidentified=unidentified,
    )


def annotate(rows, policy, now, own, custom=()):
    groups = {}
    for r in rows:
        if r["kind"] in ("CHAT", "SOS"):
            continue
        if r["incident"]:
            groups.setdefault(r["incident"], []).append(r)
        category = r["kind"] if r["kind"] in TAGS or r["kind"] in custom else "OTHER"
        hours = policy.get(category, policy.get("ALL", 0))
        end = r["keep_until"]
        if end is None and hours:
            end = r["created"] + hours * 3600
        r["expires"] = end or None
        r["expired"] = bool(end and end < now)
    for members in groups.values():
        counts = sources(members, own)
        for member in members:
            member["sources"] = counts


def eligible(row):
    return (
        row["kind"] not in ("CHAT", "SOS")
        and row["status"] != "Declined"
        and row["lon"] is not None
        and not row.get("expired")
    )


def candidates(db, rows, rid):
    """Compare only the open report's group with other groups, not every pair."""
    active = sorted(
        (r for r in rows if eligible(r)), key=lambda r: (r["created"], r["id"])
    )
    units = {}
    for r in active:
        units.setdefault(r["incident"] or -r["id"], []).append(r)
    selected = next((r for r in active if r["id"] == rid), None)
    if not selected:
        return []
    mine = units.pop(selected["incident"] or -rid)
    apart = db.execute("select a,b from apart")
    blocked = set()
    ids = {r["id"] for r in mine}
    for a, b in apart:
        if a in ids:
            blocked.add(b)
        if b in ids:
            blocked.add(a)
    result = []
    for unit in units.values():
        a, b = sorted((mine[0], unit[0]), key=lambda r: (r["created"], r["id"]))
        if (
            a["kind"] == b["kind"]
            and b["created"] - a["created"] <= 7200
            and distance((a["lon"], a["lat"]), (b["lon"], b["lat"])) <= 250
            and not any(r["id"] in blocked for r in unit)
        ):
            result.append(unit[0]["id"])
    return result


def link(db, rows, rid, action, other):
    reports = {r["id"]: r for r in rows if r["kind"] not in ("CHAT", "SOS")}

    def members(row):
        return [
            r["id"]
            for r in reports.values()
            if row["incident"] and r["incident"] == row["incident"]
        ] or [row["id"]]

    def dismiss(left, right):
        db.executemany(
            "insert or ignore into apart values(?,?)",
            (tuple(sorted((a, b))) for a in left for b in right),
        )

    first = reports.get(rid)
    if not first:
        raise ValueError("Choose an ordinary report.")
    left = members(first)
    if action == "remove" and len(left) > 1:
        left.remove(rid)
        dismiss([rid], left)
        db.execute("update entries set incident=null where id=?", (rid,))
        if len(left) == 1:
            db.execute("update entries set incident=null where id=?", left)
        return
    second = reports.get(other)
    if not second or other in left or not eligible(first) or not eligible(second):
        raise ValueError("Choose two active reports with pins in separate groups.")
    right = members(second)
    if action == "apart":
        dismiss(left, right)
    elif action == "group":
        number = db.execute(
            "select coalesce(max(incident),0)+1 from entries"
        ).fetchone()[0]
        db.executemany(
            "update entries set incident=? where id=?",
            ((number, i) for i in left + right),
        )
    else:
        raise ValueError("Unknown grouping action.")
