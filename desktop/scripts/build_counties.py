"""Makes data/counties.json: outlines of Iowa's counties by SAME code, for weather alerts.

    python scripts/build_counties.py iowa.osm.pbf

Uses the same Geofabrik extract as build_map.py. © OpenStreetMap contributors, ODbL 1.0.
"""

import json
import math
import sys
from pathlib import Path

import osmium

STEP = 0.0015  # degrees, about 500 feet: plenty for a county line


def simplify(points):
    """Douglas-Peucker without recursion. Keeps both ends."""
    keep, stack = {0, len(points) - 1}, [(0, len(points) - 1)]
    while stack:
        a, b = stack.pop()
        (x1, y1), (x2, y2) = points[a], points[b]
        length = math.hypot(x2 - x1, y2 - y1)
        far, at = STEP, None
        for i in range(a + 1, b):
            x, y = points[i]
            d = (
                abs((x2 - x1) * (y1 - y) - (x1 - x) * (y2 - y1)) / length
                if length
                else math.hypot(x - x1, y - y1)
            )
            if d > far:
                far, at = d, i
        if at:
            keep.add(at)
            stack += [(a, at), (at, b)]
    return [points[i] for i in sorted(keep)]


class Counties(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.found = {}

    def area(self, a):
        tags = a.tags
        if tags.get("boundary") != "administrative" or tags.get("admin_level") != "6":
            return
        code = tags.get("nist:fips_code") or tags.get("ref:fips") or ""
        if len(code) == 3:
            code = tags.get("nist:state_fips", "") + code
        if not code.startswith("19") or len(code) != 5:
            return
        rings = [
            simplify([(round(n.lon, 5), round(n.lat, 5)) for n in ring])
            for ring in a.outer_rings()
        ]
        self.found["0" + code] = dict(
            name=tags["name"].removesuffix(" County"), rings=rings
        )


handler = Counties()
handler.apply_file(sys.argv[1], locations=True)
# The extract cuts Plymouth County's border short. Keep its name without an outline.
handler.found.setdefault("019149", dict(name="Plymouth", rings=[]))
if len(handler.found) != 99:
    sys.exit(f"Expected 99 counties, found {len(handler.found)}.")
Path("data/counties.json").write_text(
    json.dumps(dict(sorted(handler.found.items())), separators=(",", ":")),
    encoding="utf-8",
)
