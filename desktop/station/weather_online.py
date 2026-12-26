"""EXPERIMENTAL. Storm outlines from the National Weather Service's public feed.

Off until the owner turns it on. It asks about all of Iowa, so it doesn't say where the
station is. What it finds is shown here and never sent to the mesh. Alerts heard on the
radio never wait for it.
"""

import math
import re
import threading
import time
from datetime import datetime

FEED = "https://api.weather.gov/alerts/active?area=IA"
EVERY = 60
# Older than this, and it may no longer be true.
FRESH = 300
LARGEST = 8_000_000


def moment(text):
    try:
        at = datetime.fromisoformat(text)
        return at.timestamp() if at.tzinfo else None
    except (TypeError, ValueError):
        return None


def outlines(geometry):
    """Outer rings as [lon, lat], or nothing if any part looks wrong."""
    if not isinstance(geometry, dict):
        return []
    shapes = geometry.get("coordinates")
    if geometry.get("type") == "Polygon":
        shapes = [shapes]
    elif geometry.get("type") != "MultiPolygon":
        return []
    try:
        rings = [[[float(x), float(y)] for x, y in shape[0]] for shape in shapes]
    except (TypeError, ValueError, IndexError, KeyError):
        return []
    points = [p for ring in rings for p in ring]
    if (
        not points
        or len(points) > 5000
        or any(len(ring) < 4 for ring in rings)
        or not all(
            math.isfinite(x) and math.isfinite(y) and abs(x) <= 180 and abs(y) <= 90
            for x, y in points
        )
    ):
        return []
    return rings


def read_feed(feed):
    """Alerts in the feed. Anything we can't read is left out."""
    found = []
    features = feed.get("features") if isinstance(feed, dict) else None
    if not isinstance(features, list):
        raise ValueError("Not a list of alerts.")
    for f in features[:1000]:
        p = f.get("properties") if isinstance(f, dict) else None
        if (
            not isinstance(p, dict)
            or p.get("status") != "Actual"
            or p.get("messageType") not in ("Alert", "Update")
            or not isinstance(p.get("event"), str)
            or not isinstance(p.get("id"), str)
        ):
            continue
        end = moment(p.get("ends")) or moment(p.get("expires"))
        codes = p.get("geocode")
        codes = codes.get("SAME") if isinstance(codes, dict) else None
        if end is None or not isinstance(codes, list):
            continue
        vtec = p.get("parameters")
        vtec = vtec.get("VTEC") if isinstance(vtec, dict) else None
        office = re.search(r"\.([A-Z]{4})\.", str(vtec))
        found.append(
            dict(
                id=p["id"],
                title=p["event"][:80],
                until=end,
                counties=[
                    c for c in codes if isinstance(c, str) and re.fullmatch(r"\d{6}", c)
                ],
                office=office[1] if office else "",
                areas=outlines(f.get("geometry")),
            )
        )
    return found


def fetch():
    import json

    import requests

    with requests.get(
        FEED,
        headers={
            "User-Agent": "weather-alert-reader/1.0",
            "Accept": "application/geo+json",
        },
        timeout=15,
        stream=True,
    ) as answer:
        answer.raise_for_status()
        data = bytearray()
        for part in answer.iter_content(65536):
            data += part
            if len(data) > LARGEST:
                raise ValueError("Too large.")
    return json.loads(data)


class Online:
    def __init__(self, get=fetch):
        self.get = get
        self.alerts, self.checked, self.problem = [], 0.0, ""
        self.running = None
        # Radio alerts the feed has listed. If one goes missing, it may have been cancelled.
        self.listed = set()

    def start(self):
        if self.running:
            return
        self.running = stop = threading.Event()
        threading.Thread(target=self._run, args=(stop,), daemon=True).start()

    def stop(self):
        if self.running:
            self.running.set()
        self.running = None
        self.alerts, self.checked, self.problem = [], 0.0, ""

    def _run(self, stop):
        while not stop.is_set():
            self.check(stop)
            stop.wait(EVERY)

    def check(self, stop=None):
        try:
            found = read_feed(self.get())
        except Exception:
            # No internet is normal here. Say so, and keep trying.
            self.problem = "Can't reach the Weather Service online."
            return
        if stop is None or not stop.is_set():
            self.alerts, self.checked, self.problem = found, time.time(), ""

    def add_to(self, shown, now):
        """Adds outlines to alerts we know, and lists the ones only found online."""
        if now - self.checked > FRESH:
            return shown
        used = set()
        for a in shown:
            if a["test"] or a["drill"]:
                continue
            same = [
                o
                for o in self.alerts
                if o["title"] == a["title"]
                and o["until"] > now
                and set(o["counties"]) & set(a["counties"])
                and (not o["office"] or a["issuer"].startswith(o["office"]))
            ]
            if same:
                self.listed.add(a["key"])
                used |= {o["id"] for o in same}
                a["areas"] = [ring for o in same for ring in o["areas"]]
                a["until"] = max(a["until"], *(o["until"] for o in same))
            elif a["key"] in self.listed:
                a["unlisted"] = True
        return shown + [
            dict(
                key=o["id"],
                event="",
                title=o["title"],
                until=o["until"],
                issuer=o["office"],
                counties=[c for c in o["counties"] if c.startswith("019")],
                everywhere=False,
                test=False,
                source="online",
                sent="",
                more=0,
                drill=False,
                areas=o["areas"],
                unlisted=False,
            )
            for o in self.alerts
            if o["id"] not in used and o["until"] > now
        ]
