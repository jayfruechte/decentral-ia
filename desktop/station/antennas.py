"""Where radios on the mesh say they are.

Read from the attached radio's own list each time. Never saved, synced, put in a file or tied to a report.
"""

import math
import time

RELAYS = ("ROUTER", "ROUTER_CLIENT", "ROUTER_LATE", "REPEATER")


def _whole(v, limit):
    return type(v) is int and abs(v) <= limit


def _time(v, now):
    """Radios without a clock say 0, and some start up in the wrong year."""
    return v if type(v) is int and 1_700_000_000 < v < now + 300 else None


def _name(v):
    return v.strip()[:40] if isinstance(v, str) else ""


def antenna(number, node, own, now):
    place = node.get("position") or {}
    lat, lon = place.get("latitudeI", 0), place.get("longitudeI", 0)
    if (
        not _whole(lat, 900_000_000)
        or not _whole(lon, 1_800_000_000)
        or lat == lon == 0
    ):
        return None
    user = node.get("user") or {}
    bits = place.get("precisionBits", 0)
    return dict(
        id=number,
        name=_name(user.get("longName")) or f"Radio !{number:08x}",
        short=_name(user.get("shortName"))[:4],
        lat=lat / 1e7,
        lon=lon / 1e7,
        # Meters it could be off. None when the radio doesn't say, which isn't the same as exact.
        within=round(2 ** (32 - bits) * 111320 / 2e7, 1)
        if type(bits) is int and 1 <= bits <= 32
        else None,
        placed=_time(place.get("timestamp") or place.get("time"), now),
        heard=_time(node.get("lastHeard"), now),
        fixed=place.get("locationSource") == "LOC_MANUAL",
        relay=user.get("role") in RELAYS,
        internet=node.get("viaMqtt") is True,
        mine=number == own,
    )


def listing(device, now=None):
    now = now or time.time()
    nodes = getattr(device, "nodesByNum", None) or {}
    own = getattr(getattr(device, "localNode", None), "nodeNum", None)
    # The radio's thread adds to these while we read.
    found = [
        antenna(number, dict(node), own, now)
        for number, node in list(nodes.items())
        if type(number) is int and isinstance(node, dict)
    ]
    return sorted(
        (a for a in found if a), key=lambda a: (not a["mine"], a["name"].lower(), a["id"])
    )


def samples(now):
    """Made-up radios for the demo."""

    def node(name, short, lat, lon, age, bits=None, role="CLIENT", source=None):
        place = dict(latitudeI=round(lat * 1e7), longitudeI=round(lon * 1e7))
        if age is not None:
            place["time"] = int(now - age)
        if bits:
            place["precisionBits"] = bits
        if source:
            place["locationSource"] = source
        return dict(
            user=dict(longName="Drill " + name, shortName=short, role=role),
            position=place,
            lastHeard=int(now - (age or 600)),
        )

    class Device:
        class localNode:
            nodeNum = 1

        nodesByNum = {
            1: node("this station", "ME", 41.5990, -93.6110, 60, 32, source="LOC_MANUAL"),
            2: node("rooftop relay", "ROOF", 41.6040, -93.6290, 900, 32, "ROUTER", "LOC_MANUAL"),
            3: node("neighbor A", "NBRA", 41.5750, -93.6350, 1800, 14),
            4: node("neighbor B", "NBRB", 41.5750, -93.6350, 200000, 14),
            5: node("old handheld", "OLD", 41.5800, -93.5950, None),
        }

    return listing(Device, now)
