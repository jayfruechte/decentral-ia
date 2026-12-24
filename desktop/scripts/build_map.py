"""Run from desktop: python -m scripts.build_map data/iowa.osm.pbf"""

import gzip, itertools, json, sys
from collections import defaultdict
from pathlib import Path
import osmium
from station.streets import normalize

data = Path("data")
roads = {
    "motorway": 4,
    "trunk": 4,
    "primary": 3,
    "secondary": 2,
    "tertiary": 2,
    "residential": 1,
    "unclassified": 1,
    "living_street": 1,
    "motorway_link": 2,
    "trunk_link": 2,
    "primary_link": 2,
}
nodes = defaultdict(set)
coords = {}
features = []


def add(kind, name, rank, points, polygon=False):
    features.append(
        dict(
            type="Feature",
            properties=dict(k=kind, n=name, r=rank),
            geometry=dict(
                type="Polygon" if polygon else "LineString",
                coordinates=[points] if polygon else points,
            ),
        )
    )


class Extract(osmium.SimpleHandler):
    def way(self, w):
        t = w.tags
        rank = roads.get(t.get("highway"))
        water = t.get("natural") == "water" or t.get("waterway") == "riverbank"
        green = (
            t.get("leisure") in ("park", "golf_course", "nature_reserve")
            or t.get("landuse") in ("forest", "cemetery", "recreation_ground")
            or t.get("natural") == "wood"
        )
        stream = t.get("waterway") in ("river", "stream")
        if not (rank or water or green or stream) or len(w.nodes) < 2:
            return
        if not any(
            n.location.valid() and -93.89 < n.lon < -93.38 and 41.46 < n.lat < 41.78
            for n in w.nodes
        ):
            return
        pts = [
            [round(n.lon, 5), round(n.lat, 5)] for n in w.nodes if n.location.valid()
        ]
        if len(pts) < 2:
            return
        name = t.get("name", "")
        if rank:
            add("road", name, rank, pts)
            if name:
                for n, pt in zip(w.nodes, pts):
                    nodes[n.ref].add(name)
                    coords[n.ref] = pt
        elif stream:
            add("river", name, 2 if t["waterway"] == "river" else 1, pts)
        elif len(pts) > 3 and pts[0] == pts[-1]:
            add("water" if water else "park", name, 0, pts, True)


Extract().apply_file(sys.argv[1], locations=True, idx="flex_mem")
junctions = defaultdict(list)
for node, names in nodes.items():
    for a, b in itertools.combinations(sorted(names), 2):
        key = "&".join(sorted([normalize(a), normalize(b)]))
        if normalize(a) != normalize(b):
            junctions[key].append([*coords[node], a, b])
for filename, obj in [
    ("metro", dict(type="FeatureCollection", features=features)),
    ("junctions", junctions),
]:
    with gzip.GzipFile(data / (filename + ".json.gz"), "wb", mtime=0) as f:
        f.write(json.dumps(obj, separators=(",", ":")).encode())
print(len(features), len(junctions), junctions["6th&university"])
