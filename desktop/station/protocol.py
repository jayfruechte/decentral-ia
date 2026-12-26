"""Readable reports shared with the iPhone app. All internal points are (lon, lat)."""

import gzip
import json
import math
import re
from collections import defaultdict
from functools import lru_cache
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parents[1]
TAGS = set(
    "FIRE ROAD POWER FLOOD WEATHER MEDICAL HAZARD WATER SHELTER SUPPLIES COMMS INFO SOS".split()
)
ALIASES = dict(
    ROADS="ROAD",
    ROADBLOCK="ROAD",
    OUTAGE="POWER",
    FLOODING="FLOOD",
    WX="WEATHER",
    MED="MEDICAL",
    SUPPLY="SUPPLIES",
)
DIRECTIONS = dict(
    n="north",
    s="south",
    w="west",
    e="east",
    nw="northwest",
    ne="northeast",
    sw="southwest",
    se="southeast",
)
SUFFIXES = dict(
    st="street",
    av="avenue",
    ave="avenue",
    rd="road",
    dr="drive",
    ln="lane",
    blvd="boulevard",
    pkwy="parkway",
    ct="court",
    cir="circle",
    pl="place",
    ter="terrace",
    trl="trail",
    way="way",
    hwy="highway",
)
for lookup in (DIRECTIONS, SUFFIXES):
    lookup.update({s: s for s in lookup.values()})
WORDS = dict(
    zip(
        "first second third fourth fifth sixth seventh eighth ninth tenth".split(),
        "1st 2nd 3rd 4th 5th 6th 7th 8th 9th 10th".split(),
    )
)
WORDS.update(jr="junior", mlk="martin luther king junior")
PAIR = re.compile(r"\s*(?:&|/|@|\+)\s*|\s+(?:and|at)\s+", re.I)
POINT = re.compile(
    r"(?:^|\s|\()(-?\d{1,2}\.\d{2,})°?\s*,\s*(-?\d{1,3}\.\d{2,})°?(?=$|[\s,;.)])"
)
CENTRAL = (-93.625, 41.59)


@lru_cache(maxsize=12000)
def street(text):
    parts = re.findall("[^\\W_]+", text.lower().replace("'", "").replace("’", ""))
    direction = suffix = None
    if (
        len(parts) > 1
        and parts[0] in DIRECTIONS
        and not (len(parts) == 2 and parts[1] in SUFFIXES)
    ):
        direction = DIRECTIONS[parts.pop(0)]
    if len(parts) > 1 and direction is None and parts[-1] in DIRECTIONS:
        direction = DIRECTIONS[parts.pop()]
    if len(parts) > 1 and parts[-1] in SUFFIXES:
        suffix = SUFFIXES[parts.pop()]
    if len(parts) > 1 and parts[0] == "st":
        parts[0] = "saint"
    return " ".join(WORDS.get(w, w) for w in parts), direction, suffix


def distance(a, b):
    return 111320 * math.hypot(
        (a[0] - b[0]) * math.cos(math.radians(a[1])), a[1] - b[1]
    )


def index():
    result = defaultdict(list)
    with gzip.open(ROOT / "data/junctions.json.gz") as data:
        for items in json.load(data).values():
            for lon, lat, a, b in items:
                first, second = street(a), street(b)
                for x, y in [(first, second), (second, first)]:
                    result[(x[0], y[0])].append((x, y, (lon, lat)))
    return result


CORNERS = index()


def matches(a, b, corners=CORNERS):
    hits = []
    for first, second, point in corners.get((a[0], b[0]), []):
        if all(
            expected is None or expected == actual
            for expected, actual in zip(a + b, first + second)
        ):
            guessed = int(a[1] != first[1]) + int(b[1] != second[1])
            hits.append((guessed, point))
    if not hits:
        return []
    best = min(score for score, _ in hits)
    points = []
    for score, point in hits:
        if score == best and all(distance(point, old) >= 150 for old in points):
            points.append(point)
    return points


def tidy(head, tail):
    edges = " \t\n\r,;:-–—.()|"
    head = re.sub(r"(?:^|\s)(?:at|near|on|by)$", "", head.strip(edges), flags=re.I)
    return " ".join(filter(None, (head, tail.strip(edges))))


class Reading(NamedTuple):
    kind: str
    location: str
    detail: str
    lon: float | None = None
    lat: float | None = None
    note: str = ""


def interpret(text, areas=None):
    text = text.strip()
    chat = Reading("CHAT", "", text)
    match = re.match(r"^#([\w-]+)[:,]?(?:\s+|$)", text)
    if not match:
        return chat
    tag = match[1].upper()
    kind = ALIASES.get(tag, tag)
    if kind == "CHAT":
        kind = "#CHAT"
    body = text[match.end() :].strip()
    if not body and kind != "SOS":
        return chat
    coords = POINT.search(body)
    if coords:
        lat, lon = map(float, coords.groups())
        if abs(lat) <= 90 and abs(lon) <= 180:
            return Reading(
                kind,
                coords[0].strip(" ("),
                tidy(body[: coords.start()], body[coords.end() :]),
                lon,
                lat,
            )
    marker = re.match(r"^(?i:here)\b|^NOLOC\b", body)
    if marker:
        place = marker[0].upper()
        return Reading(
            kind,
            place,
            tidy("", body[marker.end() :]),
            note="Waiting for a recent precise position"
            if place == "HERE"
            else "Sent without a location",
        )
    areas = areas or [("Des Moines", CENTRAL, CORNERS)]
    for area, (name, center, corners) in enumerate(areas):
        for sep in PAIR.finditer(body):
            left, right = body[: sep.start()].split(), body[sep.end() :].split()
            for i in range(min(6, len(left)), 0, -1):
                a = " ".join(left[-i:])
                for j in range(min(6, len(right)), 0, -1):
                    b = " ".join(right[:j])
                    points = matches(street(a), street(b), corners)
                    if not points:
                        continue
                    location = f"{a} & {b}".strip(" |,;")
                    detail = tidy(" ".join(left[:-i]), " ".join(right[j:]))
                    if area:
                        return Reading(
                            kind,
                            location,
                            detail,
                            note=f"Crossing on {name} map. Review its location.",
                        )
                    for _, _, other in areas[1:]:
                        for point in matches(street(a), street(b), other):
                            if all(distance(point, p) >= 150 for p in points):
                                points.append(point)
                    if len(points) == 1:
                        return Reading(kind, location, detail, *points[0])
                    near = [p for p in points if distance(center, p) <= 10000]
                    if len(near) == 1:
                        return Reading(
                            kind,
                            location,
                            detail,
                            *near[0],
                            note=f"Only match within 10 km of central {name}. Other crossings exist.",
                        )
                    return Reading(
                        kind, location, detail, note=f"{len(points)} possible crossings"
                    )
    if kind not in TAGS and " | " not in body:
        return chat
    return Reading(kind, body.partition(" | ")[0], body, note="Location unclear")


def parse(text):
    return interpret(text)[:5]
