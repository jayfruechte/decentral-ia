#!/usr/bin/env python3
"""Builds the offline map package from the data fetch.sh downloaded. Standard library only.

build.py            the Des Moines map in the app
build.py REGION     tools/map/out/REGION.diamap, for any region in regions.json

The first writes to ios/App/Resources/Map:
  desmoines.mbtiles  vector tiles
  streets.json       street names and where they cross
  useful.json        hospitals, fire stations, libraries, pharmacies and drinking water
  package.json       what the package covers and when the data was current
"""
import glob, gzip, json, math, os, sqlite3, struct, sys, time, zlib
from collections import defaultdict
from multiprocessing import Pool

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "..", "ios", "App", "Resources", "Map")
REGION = sys.argv[1] if len(sys.argv) > 1 else "desmoines"
BUNDLED = REGION == "desmoines"
with open(os.path.join(HERE, "regions.json")) as regions:
    region = json.load(regions).get(REGION) or sys.exit(f"Add {REGION} to regions.json first")
NAME, BOUNDS, CENTER = region["name"], region["bounds"], region["center"]  # west, south, east, north
DATA = os.path.join(HERE, "build", "" if BUNDLED else REGION)
if not BUNDLED:
    OUT = os.path.join(HERE, "out")
MINZOOM, MAXZOOM, EXTENT, BUFFER = 8, 14, 4096, 80

ROAD = {"motorway": ("highway", 0), "trunk": ("highway", 0), "primary": ("major", 0), "secondary": ("major", 10),
        "tertiary": ("medium", 11), "motorway_link": ("link", 12), "trunk_link": ("link", 12),
        "primary_link": ("link", 12), "secondary_link": ("link", 13), "tertiary_link": ("link", 13),
        "unclassified": ("minor", 13), "residential": ("minor", 13), "living_street": ("minor", 13)}
PLACE_ZOOM = {"city": 0, "town": 8, "village": 10, "suburb": 11, "neighbourhood": 13}


def project(lon, lat):
    """Web Mercator, 0 to 1 across the world, y down."""
    s = math.sin(math.radians(lat))
    return lon / 360 + 0.5, 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)


def load(pattern):
    seen, stamp = {}, None
    files = sorted(glob.glob(os.path.join(DATA, pattern)))
    if not files:
        sys.exit(f"No {pattern}; run fetch.sh first")
    for path in files:
        with open(path) as f:
            data = json.load(f)
        stamp = data["osm3s"]["timestamp_osm_base"]
        for e in data["elements"]:
            seen[(e["type"], e["id"])] = e
    return list(seen.values()), stamp


def line(points):
    return [project(p["lon"], p["lat"]) for p in points if p]


def join(lines):
    """Joins lines that meet end to end, so long streets get long labels."""
    ends, alive = defaultdict(set), {}
    for i, l in enumerate(lines):
        alive[i] = l
        ends[l[0]].add(i)
        ends[l[-1]].add(i)
    for i in list(alive):
        if i not in alive:
            continue
        grown = True
        while grown:
            grown = False
            l = alive[i]
            for end in (l[-1], l[0]):
                others = [j for j in ends[end] if j != i and j in alive]
                if len(others) != 1 or l[0] == l[-1]:
                    continue
                j = others[0]
                m = alive.pop(j)
                ends[m[0]].discard(j)
                ends[m[-1]].discard(j)
                ends[l[0]].discard(i)
                ends[l[-1]].discard(i)
                if end == l[-1]:
                    l = l + (m if m[0] == end else m[::-1])[1:]
                else:
                    l = (m if m[-1] == end else m[::-1]) + l[1:]
                alive[i] = l
                ends[l[0]].add(i)
                ends[l[-1]].add(i)
                grown = True
                break
    return list(alive.values())


def area(ring):
    return sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring, ring[1:] + ring[:1])) / 2


def simplify(points, tolerance):
    if len(points) < 3:
        return points
    keep, stack = {0, len(points) - 1}, [(0, len(points) - 1)]
    while stack:
        a, b = stack.pop()
        (x1, y1), (x2, y2) = points[a], points[b]
        dx, dy = x2 - x1, y2 - y1
        size = dx * dx + dy * dy
        worst, at = tolerance * tolerance, None
        for i in range(a + 1, b):
            px, py = points[i][0] - x1, points[i][1] - y1
            t = max(0, min(1, (px * dx + py * dy) / size)) if size else 0
            d = (px - t * dx) ** 2 + (py - t * dy) ** 2
            if d > worst:
                worst, at = d, i
        if at:
            keep.add(at)
            stack += [(a, at), (at, b)]
    return [points[i] for i in sorted(keep)]


def clip_line(points, lo, hi):
    parts, current = [], []
    for (x1, y1), (x2, y2) in zip(points, points[1:]):
        t0, t1, dx, dy = 0.0, 1.0, x2 - x1, y2 - y1
        inside = True
        for p, q in ((-dx, x1 - lo), (dx, hi - x1), (-dy, y1 - lo), (dy, hi - y1)):
            if p == 0:
                if q < 0:
                    inside = False
            elif p < 0:
                t0 = max(t0, q / p)
            else:
                t1 = min(t1, q / p)
        if not inside or t0 > t1:
            if current:
                parts.append(current)
                current = []
            continue
        a, b = (x1 + t0 * dx, y1 + t0 * dy), (x1 + t1 * dx, y1 + t1 * dy)
        if t0 > 0 and current:
            parts.append(current)
            current = []
        current = current or [a]
        current.append(b)
        if t1 < 1:
            parts.append(current)
            current = []
    return parts + ([current] if current else [])


def clip_ring(ring, lo, hi):
    for axis, limit, above in ((0, lo, True), (0, hi, False), (1, lo, True), (1, hi, False)):
        out = []
        for a, b in zip(ring, ring[1:] + ring[:1]):
            ina = a[axis] >= limit if above else a[axis] <= limit
            inb = b[axis] >= limit if above else b[axis] <= limit
            if ina != inb:
                t = (limit - a[axis]) / (b[axis] - a[axis])
                cross = [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]
                cross[axis] = limit
                if ina:
                    out += [tuple(cross)]
                else:
                    out += [tuple(cross), b]
            elif ina:
                out.append(b)
        ring = out
        if not ring:
            break
    return ring


def snap(points):
    out = []
    for x, y in points:
        p = (round(x), round(y))
        if not out or out[-1] != p:
            out.append(p)
    return out


# --- Mapbox Vector Tile encoding ---
def varint(n):
    out = bytearray()
    while n > 0x7F:
        out.append(n & 0x7F | 0x80)
        n >>= 7
    out.append(n)
    return bytes(out)


def blob(field, data):
    return varint(field << 3 | 2) + varint(len(data)) + data


def zig(n):
    return n << 1 if n >= 0 else (-n << 1) - 1


def geometry(kind, parts):
    out, x, y = [], 0, 0
    if kind == 1:
        out.append(len(parts) << 3 | 1)
    for part in parts:
        if kind != 1:
            out.append(1 << 3 | 1)
        for i, (px, py) in enumerate(part):
            if i == 1:
                out.append((len(part) - 1) << 3 | 2)
            out += [zig(px - x), zig(py - y)]
            x, y = px, py
        if kind == 3:
            out.append(1 << 3 | 7)
    return b"".join(map(varint, out))


def layer(name, features):
    keys, values, body = {}, {}, b""
    for kind, parts, props in features:
        tags = b""
        for k, v in props.items():
            tags += varint(keys.setdefault(k, len(keys))) + varint(values.setdefault(v, len(values)))
        body += blob(2, blob(2, tags) + varint(3 << 3) + varint(kind) + blob(4, geometry(kind, parts)))
    out = varint(15 << 3) + varint(2) + blob(1, name.encode()) + body
    out += b"".join(blob(3, k.encode()) for k in keys)
    out += b"".join(blob(4, blob(1, v.encode())) for v in values)
    return blob(3, out + varint(5 << 3) + varint(EXTENT))


def make_tile(job):
    z, x, y, features = job
    layers, scale, lo, hi = defaultdict(list), 2 ** z * EXTENT, -BUFFER, EXTENT + BUFFER
    ox, oy = x * EXTENT, y * EXTENT
    for name, kind, parts, props in features:
        done = []
        for part in parts:
            pts = [(px * scale - ox, py * scale - oy) for px, py in part]
            if kind == 1:
                if 0 <= pts[0][0] < EXTENT and 0 <= pts[0][1] < EXTENT:
                    done.append(snap(pts))
            elif kind == 2:
                for piece in clip_line(pts, lo, hi):
                    piece = snap(simplify(piece, 6 if z < MAXZOOM else 2))
                    if len(piece) > 1:
                        done.append(piece)
            else:
                hole = area(part) < 0
                ring = snap(simplify(clip_ring(pts, lo, hi), 6 if z < MAXZOOM else 2))
                if len(ring) > 1 and ring[0] == ring[-1]:
                    ring.pop()
                if len(ring) > 2 and abs(area(ring)) > 40:
                    done.append(ring if (area(ring) < 0) == hole else ring[::-1])
                elif not hole:
                    break  # the outline vanished, so its holes don't matter
        if done:
            layers[name].append((kind, done, props))
    if not layers:
        return None
    return z, x, y, gzip.compress(b"".join(layer(n, f) for n, f in sorted(layers.items())), 9, mtime=0)


def rings(element):
    """Closed outlines, outer first (positive area), then holes (negative area)."""
    if element["type"] == "way":
        groups = {"outer": [line(element["geometry"])]}
    else:
        groups = defaultdict(list)
        for m in element["members"]:
            if m["type"] == "way" and m.get("geometry"):
                pts = line(m["geometry"])
                if len(pts) > 1:
                    groups["inner" if m["role"] == "inner" else "outer"].append(pts)
    outers = [r[:-1] for r in join(groups["outer"]) if len(r) > 3 and r[0] == r[-1]]
    inners = [r[:-1] for r in join(groups.get("inner", [])) if len(r) > 3 and r[0] == r[-1]]
    outers = [r if area(r) > 0 else r[::-1] for r in outers]
    inners = [r if area(r) < 0 else r[::-1] for r in inners]

    def contains(ring, p):
        hit = False
        for (x1, y1), (x2, y2) in zip(ring, ring[1:] + ring[:1]):
            if (y1 > p[1]) != (y2 > p[1]) and p[0] < (x2 - x1) * (p[1] - y1) / (y2 - y1) + x1:
                hit = not hit
        return hit
    return [[o] + [i for i in inners if contains(o, i[0])] for o in outers]


def street_index(roads):
    names, at, found = {}, defaultdict(set), defaultdict(list)
    for r in roads:
        name = r.get("tags", {}).get("name")
        if not name or r["tags"]["highway"].endswith("_link"):
            continue
        i = names.setdefault(name, len(names))
        for node, p in zip(r["nodes"], r["geometry"]):
            if p:
                at[(node, p["lat"], p["lon"])].add(i)
    for (_, lat, lon), ids in at.items():
        ids = sorted(ids)
        for n, a in enumerate(ids):
            for b in ids[n + 1:]:
                found[(a, b)].append((lat, lon))
    crossings = []
    for (a, b), points in sorted(found.items()):
        groups = []  # a divided road crosses twice, a few meters apart: that's one place
        for lat, lon in points:
            for g in groups:
                if math.hypot((lat - g[0][0]) * 111320, (lon - g[0][1]) * 83300) < 150:
                    g.append((lat, lon))
                    break
            else:
                groups.append([(lat, lon)])
        for g in groups:
            crossings.append([a, b, round(sum(p[0] for p in g) / len(g) * 1e5), round(sum(p[1] for p in g) / len(g) * 1e5)])
    return {"streets": list(names), "crossings": crossings}


def useful(elements):
    """Places people look for in an emergency. The map data says they exist, not that they're open."""
    def meters(a, b):
        return math.hypot((a["lat"] - b["lat"]) * 111320, (a["lon"] - b["lon"]) * 111320 * math.cos(math.radians(a["lat"])))
    found = []
    for e in elements:
        t, c = e["tags"], e.get("center", e)
        # A tap can also be a fountain or a washhouse. The apps refuse a map with a kind they don't know.
        kind = "hospital" if t.get("healthcare") == "hospital" else t.get("amenity")
        if kind not in ("hospital", "fire_station", "library", "pharmacy", "drinking_water"):
            kind = "drinking_water"
        if "lat" not in c or t.get("drinking_water") == "no" or (kind != "hospital" and t.get("access") in ("private", "no")):
            continue
        street = " ".join(t[k] for k in ("addr:housenumber", "addr:street") if k in t) if "addr:street" in t else ""
        place = {"kind": kind, "name": t.get("name", ""), "lat": round(c["lat"], 5), "lon": round(c["lon"], 5),
                 "address": ", ".join(x for x in (street, t.get("addr:city", "")) if x), "phone": t.get("phone", "").split(";")[0].strip()}
        found.append({k: v for k, v in place.items() if v != ""})
    kept = []
    # Named ones first: a nameless building on a hospital's grounds, or the same place drawn twice, isn't another place.
    for p in sorted(found, key=lambda p: (p["kind"], "name" not in p, p.get("name", ""), p["lat"], p["lon"])):
        near = 400 if p["kind"] == "hospital" and "name" not in p else 150
        if p["kind"] != "drinking_water" and any(
                k["kind"] == p["kind"] and p.get("name", k.get("name")) == k.get("name") and meters(k, p) < near for k in kept):
            continue
        kept.append(p)
    return kept


def main():
    started = time.time()
    roads, stamp = load("roads-*.json")
    areas, _ = load("areas.json")
    places, _ = load("places.json")
    features = []  # (minzoom, layer, kind, parts, props)

    grouped = defaultdict(list)
    for r in roads:
        kind, zoom = ROAD[r["tags"]["highway"]]
        pts = line(r["geometry"])
        if len(pts) > 1:
            grouped[(zoom, kind, r["tags"].get("name", ""), r["tags"].get("ref", "").split(";")[0])].append(pts)
    for (zoom, kind, name, ref), lines in grouped.items():
        props = {"class": kind, **({"name": name} if name else {}), **({"ref": ref} if ref else {})}
        features += [(zoom, "road", 2, [l], props) for l in join(lines)]

    for e in areas:
        t = e.get("tags", {})
        name = {"name": t["name"]} if "name" in t else {}
        if t.get("waterway"):
            features.append((9 if t["waterway"] == "river" else 13, "waterway", 2, [line(e["geometry"])],
                             {"class": t["waterway"], **name}))
        elif t.get("railway"):
            features.append((12, "rail", 2, [line(e["geometry"])], {"class": "rail"}))
        elif t.get("aeroway"):
            features.append((11, "runway", 2, [line(e["geometry"])], {"class": "runway"}))
        else:
            kind = "water" if t.get("natural") == "water" else "park"
            for shape in rings(e):
                features.append((8 if kind == "water" else 10, kind, 3, shape, {"class": kind, **name}))

    for e in places:
        t, c = e["tags"], e.get("center", e)
        if "name" not in t or "lat" not in c:
            continue
        spot = [[project(c["lon"], c["lat"])]]
        if "place" in t:
            features.append((PLACE_ZOOM[t["place"]], "place", 1, spot, {"class": t["place"], "name": t["name"]}))
        else:
            features.append((13, "poi", 1, spot, {"class": t["amenity"], "name": t["name"]}))

    (x0, y0), (x1, y1) = project(BOUNDS[0], BOUNDS[3]), project(BOUNDS[2], BOUNDS[1])
    tiles = defaultdict(list)
    for zoom, name, kind, parts, props in features:
        xs, ys = [p[0] for part in parts for p in part], [p[1] for part in parts for p in part]
        for z in range(max(zoom, MINZOOM), MAXZOOM + 1):
            n, pad = 2 ** z, BUFFER / EXTENT
            for x in range(int(max(min(xs), x0) * n - pad), int(min(max(xs), x1) * n + pad) + 1):
                for y in range(int(max(min(ys), y0) * n - pad), int(min(max(ys), y1) * n + pad) + 1):
                    if int(x0 * n) <= x <= int(x1 * n) and int(y0 * n) <= y <= int(y1 * n):
                        tiles[(z, x, y)].append((name, kind, parts, props))

    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, "desmoines.mbtiles" if BUNDLED else REGION + ".diamap")
    if os.path.exists(path):
        os.remove(path)
    with Pool(max(1, (os.cpu_count() or 2) // 2)) as pool:
        made = [t for t in pool.imap_unordered(make_tile, ((*k, v) for k, v in tiles.items()), 8) if t]
    db = sqlite3.connect(path)
    db.executescript("CREATE TABLE metadata(name TEXT, value TEXT);"
                     "CREATE TABLE tiles(zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB);"
                     "CREATE UNIQUE INDEX tile_index ON tiles(zoom_level, tile_column, tile_row);")
    db.executemany("INSERT INTO tiles VALUES(?,?,?,?)", sorted((z, x, 2 ** z - 1 - y, d) for z, x, y, d in made))
    layers = sorted({f[1] for f in features})
    db.executemany("INSERT INTO metadata VALUES(?,?)", {
        "name": NAME, "format": "pbf", "type": "baselayer", "version": "1",
        "minzoom": str(MINZOOM), "maxzoom": str(MAXZOOM), "bounds": ",".join(map(str, BOUNDS)),
        "center": f"{CENTER[0]},{CENTER[1]},12", "attribution": "© OpenStreetMap contributors",
        "json": json.dumps({"vector_layers": [{"id": n, "fields": {"class": "String", "name": "String", "ref": "String"},
                                               "minzoom": MINZOOM, "maxzoom": MAXZOOM} for n in layers]}),
    }.items())
    index = street_index(roads)
    elements, checked = load("useful.json")
    extras = {"streets.json": index, "useful.json": {"dataDate": checked, "places": useful(elements)}}
    texts = {name: json.dumps(data, ensure_ascii=False, separators=(",", ":")) for name, data in extras.items()}
    if not BUNDLED:
        db.execute("CREATE TABLE files(name TEXT PRIMARY KEY, data BLOB)")
        db.executemany("INSERT INTO files VALUES(?,?)", [(n, zlib.compress(t.encode(), 9)) for n, t in texts.items()])
        db.executemany("INSERT INTO metadata VALUES(?,?)", [("dia_version", "1"), ("dia_id", REGION), ("dia_date", stamp)])
    db.commit()
    db.execute("VACUUM")
    db.close()

    if BUNDLED:
        for name, text in texts.items():
            with open(os.path.join(OUT, name), "w") as f:
                f.write(text)
        with open(os.path.join(OUT, "package.json"), "w") as f:
            json.dump({"name": NAME, "bounds": BOUNDS, "dataDate": stamp, "minZoom": MINZOOM, "maxZoom": MAXZOOM,
                       "attribution": "© OpenStreetMap contributors", "license": "ODbL-1.0"}, f, ensure_ascii=False, indent=2)
    print(f"{len(made)} tiles, {os.path.getsize(path) / 1e6:.1f} MB; {len(index['streets'])} streets, "
          f"{len(index['crossings'])} crossings; {time.time() - started:.0f} s")


if __name__ == "__main__":
    main()
