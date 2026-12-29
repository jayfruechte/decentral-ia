// Turns OpenStreetMap data into a .diamap file. The same steps as tools/map/build.py, for a browser.
// No page or network code here, so the tests can run it in Node.
import { gzipSync, strToU8, zlibSync } from "fflate";

export const MINZOOM = 8, MAXZOOM = 14;
const EXTENT = 4096, BUFFER = 80;
const ROADS = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link";
const ROAD = {
  motorway: ["highway", 0], trunk: ["highway", 0], primary: ["major", 0], secondary: ["major", 10], tertiary: ["medium", 11],
  motorway_link: ["link", 12], trunk_link: ["link", 12], primary_link: ["link", 12], secondary_link: ["link", 13], tertiary_link: ["link", 13],
  unclassified: ["minor", 13], residential: ["minor", 13], living_street: ["minor", 13],
};
const PLACE_ZOOM = { city: 0, town: 8, village: 10, hamlet: 11, suburb: 11, neighbourhood: 13 };

/** What to ask an Overpass server for. `bounds` is west, south, east, north. */
export function queries([w, s, e, n]) {
  const b = `${s},${w},${n},${e}`, ask = (body, time = 120) => `[out:json][timeout:${time}];${body}`;
  return {
    count: ask(`way[highway~'^(${ROADS})$'](${b});out count;`, 60),
    roads: ask(`way[highway~'^(${ROADS})$'](${b});out body geom qt;`),
    areas: ask(`(way[natural=water](${b});relation[natural=water](${b});way[natural=coastline](${b});way[waterway~'^(river|stream|canal)$'](${b});way[leisure~'^(park|nature_reserve|golf_course)$'](${b});relation[leisure~'^(park|nature_reserve)$'](${b});way[landuse=cemetery](${b});way[aeroway=runway](${b});way[railway=rail](${b}););out body geom qt;`),
    places: ask(`(node[place~'^(city|town|village|hamlet|suburb|neighbourhood)$'](${b});nwr[amenity~'^(hospital|fire_station)$'](${b}););out tags center qt;`),
    useful: ask(`(nwr[amenity~'^(hospital|fire_station|library|pharmacy|drinking_water)$'](${b});nwr[healthcare=hospital](${b});nwr[man_made=water_tap][drinking_water=yes](${b}););out tags center qt;`),
  };
}

/** Web Mercator, 0 to 1 across the world, y down. */
export function project(lon, lat) {
  const s = Math.sin((lat * Math.PI) / 180);
  return [lon / 360 + 0.5, 0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)];
}
const line = (points) => (points ?? []).filter(Boolean).map((p) => project(p.lon, p.lat));
const same = (a, b) => a[0] === b[0] && a[1] === b[1];
const id = (p) => p[0] + "," + p[1];

/** Joins lines that meet end to end, so long streets get long labels. `oriented` never turns one around. */
export function join(lines, oriented = false) {
  const alive = new Map(), ends = new Map();
  const at = (p) => ends.get(id(p)) ?? (ends.set(id(p), new Set()), ends.get(id(p)));
  const put = (i, l) => { alive.set(i, l); at(l[0]).add(i); at(l.at(-1)).add(i); };
  const take = (i) => { const l = alive.get(i); at(l[0]).delete(i); at(l.at(-1)).delete(i); alive.delete(i); return l; };
  lines.forEach((l, i) => put(i, l));
  for (const i of [...alive.keys()]) {
    if (!alive.has(i)) continue;
    for (let grown = true; grown; ) {
      grown = false;
      const l = alive.get(i);
      if (same(l[0], l.at(-1))) break;
      for (const tail of [true, false]) {
        const end = tail ? l.at(-1) : l[0];
        const others = [...at(end)].filter((j) => j !== i);
        if (others.length !== 1) continue;
        const m = alive.get(others[0]);
        if (same(m[0], m.at(-1))) continue;
        const straight = same(tail ? m[0] : m.at(-1), end);
        if (oriented && !straight) continue;
        take(others[0]);
        take(i);
        const next = straight ? m : [...m].reverse();
        put(i, tail ? [...l, ...next.slice(1)] : [...next, ...l.slice(1)]);
        grown = true;
        break;
      }
    }
  }
  return [...alive.values()];
}

export function area(ring) {
  let sum = 0;
  for (let i = 0; i < ring.length; i++) {
    const a = ring[i], b = ring[(i + 1) % ring.length];
    sum += a[0] * b[1] - b[0] * a[1];
  }
  return sum / 2;
}

function simplify(points, tolerance) {
  if (points.length < 3) return points;
  const keep = new Uint8Array(points.length), stack = [[0, points.length - 1]];
  keep[0] = keep[points.length - 1] = 1;
  while (stack.length) {
    const [a, b] = stack.pop(), [x1, y1] = points[a];
    const dx = points[b][0] - x1, dy = points[b][1] - y1, size = dx * dx + dy * dy;
    let worst = tolerance * tolerance, found = 0;
    for (let i = a + 1; i < b; i++) {
      const px = points[i][0] - x1, py = points[i][1] - y1;
      const t = size ? Math.max(0, Math.min(1, (px * dx + py * dy) / size)) : 0;
      const d = (px - t * dx) ** 2 + (py - t * dy) ** 2;
      if (d > worst) { worst = d; found = i; }
    }
    if (found) { keep[found] = 1; stack.push([a, found], [found, b]); }
  }
  return points.filter((_, i) => keep[i]);
}

/** Cuts a line to a box. Returns the pieces inside, in the direction it was drawn. */
export function clipLine(points, x0, y0, x1, y1) {
  const parts = [];
  let current = [];
  const flush = () => { if (current.length) parts.push(current); current = []; };
  for (let i = 1; i < points.length; i++) {
    const [ax, ay] = points[i - 1], dx = points[i][0] - ax, dy = points[i][1] - ay;
    let t0 = 0, t1 = 1, inside = true;
    for (const [p, q] of [[-dx, ax - x0], [dx, x1 - ax], [-dy, ay - y0], [dy, y1 - ay]]) {
      if (p === 0) { if (q < 0) inside = false; }
      else if (p < 0) t0 = Math.max(t0, q / p);
      else t1 = Math.min(t1, q / p);
    }
    if (!inside || t0 > t1) { flush(); continue; }
    if (t0 > 0) flush();
    if (!current.length) current.push([ax + t0 * dx, ay + t0 * dy]);
    current.push(t1 < 1 ? [ax + t1 * dx, ay + t1 * dy] : points[i]);
    if (t1 < 1) flush();
  }
  flush();
  return parts;
}

function clipRing(ring, lo, hi) {
  for (const [axis, limit, above] of [[0, lo, true], [0, hi, false], [1, lo, true], [1, hi, false]]) {
    const out = [];
    for (let i = 0; i < ring.length; i++) {
      const a = ring[i], b = ring[(i + 1) % ring.length];
      const ina = above ? a[axis] >= limit : a[axis] <= limit, inb = above ? b[axis] >= limit : b[axis] <= limit;
      if (ina !== inb) {
        const t = (limit - a[axis]) / (b[axis] - a[axis]);
        const cross = [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])];
        cross[axis] = limit;
        out.push(cross);
      }
      if (inb) out.push(b);
    }
    ring = out;
    if (!ring.length) break;
  }
  return ring;
}

function snap(points) {
  const out = [];
  for (const [x, y] of points) {
    const p = [Math.round(x), Math.round(y)];
    if (!out.length || !same(out.at(-1), p)) out.push(p);
  }
  return out;
}

function contains(ring, p) {
  let hit = false;
  for (let i = 0; i < ring.length; i++) {
    const [x1, y1] = ring[i], [x2, y2] = ring[(i + 1) % ring.length];
    if (y1 > p[1] !== y2 > p[1] && p[0] < ((x2 - x1) * (p[1] - y1)) / (y2 - y1) + x1) hit = !hit;
  }
  return hit;
}
const turned = (ring, positive) => (area(ring) > 0 === positive ? ring : [...ring].reverse());
const nest = (outers, inners) => outers.map((o) => [o, ...inners.filter((i) => contains(o, i[0]))]);

/** Closed outlines, outer first (positive area), then holes (negative area). */
function rings(element) {
  const groups = { outer: [], inner: [] };
  if (element.type === "way") groups.outer.push(line(element.geometry));
  else
    for (const m of element.members ?? []) {
      const pts = m.type === "way" ? line(m.geometry) : [];
      if (pts.length > 1) groups[m.role === "inner" ? "inner" : "outer"].push(pts);
    }
  const whole = (lines) => join(lines).filter((r) => r.length > 3 && same(r[0], r.at(-1))).map((r) => r.slice(0, -1));
  return nest(whole(groups.outer).map((r) => turned(r, true)), whole(groups.inner).map((r) => turned(r, false)));
}

/**
 * The sea inside a box. Coastlines are drawn with land on their left and water on their right, and the map data has
 * no other sign of where the sea is. Empty when there's no coast to go by.
 */
export function sea(coast, [w, s, e, n]) {
  const [x0, y0] = project(w, n), [x1, y1] = project(e, s);
  const width = x1 - x0, height = y1 - y0, islands = [], ponds = [], open = [];
  for (const l of join(coast, true)) {
    const parts = clipLine(l, x0, y0, x1, y1);
    if (same(l[0], l.at(-1))) {
      if (parts.length === 1 && same(parts[0][0], parts[0].at(-1)) && parts[0].length === l.length) {
        // Land on the left means it runs counterclockwise, which is a negative area with y pointing down.
        const ring = l.slice(0, -1);
        (area(ring) < 0 ? islands : ponds).push(ring);
        continue;
      }
      // The first and last pieces are one, if the ring happened to start inside the box.
      if (parts.length > 1 && same(parts[0][0], parts.at(-1).at(-1))) parts[0] = [...parts.pop(), ...parts[0].slice(1)];
    }
    open.push(...parts.filter((p) => p.length > 1));
  }
  // How far around the edge a point is, clockwise from the northwest corner.
  const around = ([x, y]) => {
    const gaps = [Math.abs(y - y0) / height, Math.abs(x - x1) / width, Math.abs(y - y1) / height, Math.abs(x - x0) / width];
    const side = gaps.indexOf(Math.min(...gaps));
    if (gaps[side] > 1e-6) return null; // a loose end inside the box: broken data
    return side + [(x - x0) / width, (y - y0) / height, (x1 - x) / width, (y1 - y) / height][side];
  };
  const corners = [[x0, y0], [x1, y0], [x1, y1], [x0, y1]];
  const pieces = open.map((points) => ({ points, from: around(points[0]), to: around(points.at(-1)) }))
    .filter((p) => p.from !== null && p.to !== null);
  const outers = ponds.map((r) => turned(r, true)), left = new Set(pieces);
  while (left.size) {
    const first = left.values().next().value, ring = [];
    for (let piece = first; ; ) {
      left.delete(piece);
      ring.push(...piece.points);
      // Clockwise along the edge keeps the box, and so the water, on the right.
      let next, gap = Infinity;
      for (const p of [...left, first]) {
        const d = (p.from - piece.to + 4) % 4;
        if (d < gap) { gap = d; next = p; }
      }
      for (let c = Math.floor(piece.to) + 1; c < piece.to + gap; c++) ring.push(corners[c % 4]);
      if (next === first) break;
      piece = next;
    }
    if (ring.length > 2) outers.push(turned(ring, true));
  }
  if (!pieces.length && islands.length) outers.push(turned(corners, true));
  return nest(outers, islands.map((r) => turned(r, false)));
}

// --- Mapbox Vector Tile encoding ---
class Bytes {
  data = new Uint8Array(256);
  size = 0;
  room(n) {
    if (this.size + n <= this.data.length) return;
    const bigger = new Uint8Array(Math.max(this.data.length * 2, this.size + n));
    bigger.set(this.data.subarray(0, this.size));
    this.data = bigger;
  }
  varint(n) {
    this.room(6);
    while (n > 0x7f) { this.data[this.size++] = (n & 0x7f) | 0x80; n >>>= 7; }
    this.data[this.size++] = n;
    return this;
  }
  blob(field, bytes) {
    this.varint((field << 3) | 2).varint(bytes.length).room(bytes.length);
    this.data.set(bytes, this.size);
    this.size += bytes.length;
    return this;
  }
  done() { return this.data.subarray(0, this.size); }
}
const zig = (n) => (n >= 0 ? n * 2 : -n * 2 - 1);

function geometry(kind, parts) {
  const out = new Bytes();
  let x = 0, y = 0;
  if (kind === 1) out.varint((parts.length << 3) | 1);
  for (const part of parts) {
    if (kind !== 1) out.varint(9);
    part.forEach(([px, py], i) => {
      if (i === 1) out.varint(((part.length - 1) << 3) | 2);
      out.varint(zig(px - x)).varint(zig(py - y));
      [x, y] = [px, py];
    });
    if (kind === 3) out.varint(15);
  }
  return out.done();
}

function encodeLayer(name, features) {
  const keys = new Map(), values = new Map(), body = new Bytes();
  const index = (map, k) => map.get(k) ?? (map.set(k, map.size), map.size - 1);
  body.varint(15 << 3).varint(2).blob(1, strToU8(name));
  for (const [kind, parts, props] of features) {
    const tags = new Bytes();
    for (const [k, v] of Object.entries(props)) tags.varint(index(keys, k)).varint(index(values, v));
    body.blob(2, new Bytes().blob(2, tags.done()).varint(3 << 3).varint(kind).blob(4, geometry(kind, parts)).done());
  }
  for (const k of keys.keys()) body.blob(3, strToU8(k));
  for (const v of values.keys()) body.blob(4, new Bytes().blob(1, strToU8(v)).done());
  return body.varint(5 << 3).varint(EXTENT).done();
}

function makeTile(z, x, y, features) {
  const layers = new Map(), scale = 2 ** z * EXTENT, lo = -BUFFER, hi = EXTENT + BUFFER;
  const ox = x * EXTENT, oy = y * EXTENT, rough = z < MAXZOOM ? 6 : 2;
  for (const [name, kind, parts, props] of features) {
    const done = [];
    for (const part of parts) {
      const pts = part.map(([px, py]) => [px * scale - ox, py * scale - oy]);
      if (kind === 1) {
        if (pts[0][0] >= 0 && pts[0][0] < EXTENT && pts[0][1] >= 0 && pts[0][1] < EXTENT) done.push(snap(pts));
      } else if (kind === 2) {
        for (const piece of clipLine(pts, lo, lo, hi, hi)) {
          const p = snap(simplify(piece, rough));
          if (p.length > 1) done.push(p);
        }
      } else {
        const hole = area(part) < 0, ring = snap(simplify(clipRing(pts, lo, hi), rough));
        if (ring.length > 1 && same(ring[0], ring.at(-1))) ring.pop();
        if (ring.length > 2 && Math.abs(area(ring)) > 40) done.push(turned(ring, !hole));
        else if (!hole) break; // the outline vanished, so its holes don't matter
      }
    }
    if (done.length) layers.get(name)?.push([kind, done, props]) ?? layers.set(name, [[kind, done, props]]);
  }
  if (!layers.size) return null;
  const out = new Bytes();
  for (const name of [...layers.keys()].sort()) out.blob(3, encodeLayer(name, layers.get(name)));
  return gzipSync(out.done(), { level: 9, mtime: 0 });
}

// Letters the iPhone app has shapes for. One it lacks would blank every label around it.
const DRAWS = /^[\u0020-\u0fff\u1e00-\u20ff\u2100-\u21ff\u2e80-\u9fff\uac00-\ud7af\uf900-\ufeff\uff00-\uffef]*$/u;
/** The name on local signs, or an English one where the app can't draw it. */
export function label(tags) {
  return [tags.name, tags["name:en"], tags.int_name].find((n) => n && DRAWS.test(n)) ?? "";
}

export function streetIndex(roads, keeps = () => true) {
  const names = new Map(), at = new Map(), found = new Map(), crossings = [];
  for (const r of roads) {
    const name = r.tags?.name?.slice(0, 200);
    if (!name || r.tags.highway.endsWith("_link")) continue;
    if (!names.has(name)) names.set(name, names.size);
    r.nodes.forEach((node, i) => {
      const p = r.geometry[i];
      if (!p || !keeps(p)) return;
      if (!at.has(node)) at.set(node, { p, ids: new Set() });
      at.get(node).ids.add(names.get(name));
    });
  }
  for (const { p, ids } of at.values()) {
    const list = [...ids].sort((a, b) => a - b);
    list.forEach((a, i) => list.slice(i + 1).forEach((b) => {
      const key = a + "," + b;
      if (!found.has(key)) found.set(key, []);
      found.get(key).push(p);
    }));
  }
  for (const [key, points] of found) {
    const [a, b] = key.split(",").map(Number), groups = [];
    // A divided road crosses twice, a few meters apart: that's one place.
    for (const p of points) {
      const near = groups.find((g) => meters(g[0], p) < 150);
      near ? near.push(p) : groups.push([p]);
    }
    for (const g of groups) {
      const mean = (k) => Math.round((g.reduce((sum, p) => sum + p[k], 0) / g.length) * 1e5);
      crossings.push([a, b, mean("lat"), mean("lon")]);
    }
  }
  crossings.sort((a, b) => a[0] - b[0] || a[1] - b[1] || a[2] - b[2] || a[3] - b[3]);
  return { streets: [...names.keys()], crossings };
}

function meters(a, b) {
  return Math.hypot((a.lat - b.lat) * 111320, (a.lon - b.lon) * 111320 * Math.cos((a.lat * Math.PI) / 180));
}

const KINDS = ["hospital", "fire_station", "library", "pharmacy", "drinking_water"];

/** Places people look for in an emergency. The map data says they exist, not that they're open. */
export function useful(elements, keeps = () => true) {
  const found = [], five = (n) => Math.round(n * 1e5) / 1e5;
  for (const e of elements) {
    const t = e.tags ?? {}, c = e.center ?? e;
    // A tap can also be a fountain or a washhouse. The apps refuse a map with a kind they don't know.
    const kind = t.healthcare === "hospital" ? "hospital" : KINDS.includes(t.amenity) ? t.amenity : "drinking_water";
    if (c.lat == null || !keeps(c) || t.drinking_water === "no" || (kind !== "hospital" && ["private", "no"].includes(t.access))) continue;
    const street = t["addr:street"] ? [t["addr:housenumber"], t["addr:street"]].filter(Boolean).join(" ") : "";
    const place = {
      kind, name: (t.name ?? "").slice(0, 200), lat: five(c.lat), lon: five(c.lon),
      address: [street, t["addr:city"]].filter(Boolean).join(", ").slice(0, 200), phone: (t.phone ?? "").split(";")[0].trim().slice(0, 40),
    };
    found.push(Object.fromEntries(Object.entries(place).filter(([, v]) => v !== "")));
  }
  const order = (p) => [p.kind, p.name ? 0 : 1, p.name ?? "", p.lat, p.lon];
  const compare = (a, b) => { const x = order(a), y = order(b), i = x.findIndex((v, k) => v !== y[k]); return i < 0 ? 0 : x[i] < y[i] ? -1 : 1; };
  const kept = [];
  // Named ones first: a nameless building on a hospital's grounds, or the same place drawn twice, isn't another place.
  for (const p of found.sort(compare)) {
    const near = p.kind === "hospital" && !p.name ? 400 : 150;
    if (p.kind !== "drinking_water" && kept.some((k) => k.kind === p.kind && (p.name ?? k.name) === k.name && meters(k, p) < near)) continue;
    kept.push(p);
  }
  return kept;
}

/** Tiles for every zoom, as [zoom, column, row from the south, gzipped data]. */
function tiles(bounds, features, progress) {
  const [x0, y0] = project(bounds[0], bounds[3]), [x1, y1] = project(bounds[2], bounds[1]), pad = BUFFER / EXTENT;
  const jobs = new Map();
  for (const [zoom, name, kind, parts, props] of features) {
    let l = Infinity, r = -Infinity, t = Infinity, b = -Infinity;
    for (const part of parts) for (const [x, y] of part) { l = Math.min(l, x); r = Math.max(r, x); t = Math.min(t, y); b = Math.max(b, y); }
    for (let z = Math.max(zoom, MINZOOM); z <= MAXZOOM; z++) {
      const n = 2 ** z, clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
      const [left, right, top, bottom] = [x0, x1, y0, y1].map((v) => Math.floor(v * n));
      if (r * n + pad < left || l * n - pad > right + 1 || b * n + pad < top || t * n - pad > bottom + 1) continue;
      for (let x = clamp(Math.floor(l * n - pad), left, right); x <= clamp(Math.floor(r * n + pad), left, right); x++)
        for (let y = clamp(Math.floor(t * n - pad), top, bottom); y <= clamp(Math.floor(b * n + pad), top, bottom); y++) {
          const key = z + "/" + x + "/" + y;
          if (!jobs.has(key)) jobs.set(key, []);
          jobs.get(key).push([name, kind, parts, props]);
        }
    }
  }
  const made = [];
  let done = 0;
  for (const [key, list] of jobs) {
    const [z, x, y] = key.split("/").map(Number), data = makeTile(z, x, y, list);
    if (data) made.push([z, x, 2 ** z - 1 - y, data]);
    if (++done % 25 === 0) progress?.(done / jobs.size);
  }
  return made.sort((a, b) => a[0] - b[0] || a[1] - b[1] || a[2] - b[2]);
}

/** A short name for files and for replacing an earlier copy of the same map. */
export function mapId(name, [lon, lat]) {
  const slug = name.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 26).replace(/-+$/, "");
  const spot = Math.abs(Math.round(lat * 10)) + (lat < 0 ? "s" : "n") + Math.abs(Math.round(lon * 10)) + (lon < 0 ? "w" : "e");
  return (slug || "map") + "-" + spot;
}

/** Everything that goes in the file. `data` holds the answers to `queries`. */
export function build({ name, bounds, center, data, antennas }, progress) {
  const inside = (p, slack) => p.lon >= bounds[0] - slack && p.lon <= bounds[2] + slack && p.lat >= bounds[1] - slack && p.lat <= bounds[3] + slack;
  const near = (p) => inside(p, 0.05);
  const features = [], grouped = new Map();
  for (const r of data.roads.elements) {
    const [kind, zoom] = ROAD[r.tags?.highway] ?? [], pts = line(r.geometry);
    if (!kind || pts.length < 2) continue;
    const props = { class: kind }, called = label(r.tags), ref = (r.tags.ref ?? "").split(";")[0];
    if (called) props.name = called;
    if (ref && DRAWS.test(ref)) props.ref = ref;
    const key = JSON.stringify([zoom, props]);
    if (!grouped.has(key)) grouped.set(key, { zoom, props, lines: [] });
    grouped.get(key).lines.push(pts);
  }
  for (const { zoom, props, lines } of grouped.values()) for (const l of join(lines)) features.push([zoom, "road", 2, [l], props]);

  const coast = [];
  for (const e of data.areas.elements) {
    const t = e.tags ?? {}, called = label(t), named = called ? { name: called } : {}, pts = e.type === "way" ? line(e.geometry) : [];
    if (t.natural === "coastline") { if (pts.length > 1) coast.push(pts); }
    else if (t.waterway && t.natural !== "water") { if (pts.length > 1) features.push([t.waterway === "river" ? 9 : 13, "waterway", 2, [pts], { class: t.waterway, ...named }]); }
    else if (t.railway) { if (pts.length > 1) features.push([12, "rail", 2, [pts], { class: "rail" }]); }
    else if (t.aeroway) { if (pts.length > 1) features.push([11, "runway", 2, [pts], { class: "runway" }]); }
    else {
      const kind = t.natural === "water" ? "water" : "park";
      for (const shape of rings(e)) features.push([kind === "water" ? 8 : 10, kind, 3, shape, { class: kind, ...named }]);
    }
  }
  for (const shape of sea(coast, bounds)) features.push([8, "water", 3, shape, { class: "water" }]);

  for (const e of data.places.elements) {
    const t = e.tags ?? {}, c = e.center ?? e, called = label(t);
    if (!called || c.lat == null) continue;
    const spot = [[project(c.lon, c.lat)]], place = PLACE_ZOOM[t.place];
    if (place !== undefined) features.push([place, "place", 1, spot, { class: t.place === "hamlet" ? "village" : t.place, name: called }]);
    else if (t.amenity) features.push([13, "poi", 1, spot, { class: t.amenity, name: called }]);
  }

  const made = tiles(bounds, features, progress);
  const date = data.roads.osm3s?.timestamp_osm_base ?? new Date().toISOString().slice(0, 19) + "Z";
  const layers = [...new Set(features.map((f) => f[1]))].sort();
  const streets = streetIndex(data.roads.elements, near), places = useful(data.useful.elements, near).slice(0, 5000);
  const files = { "streets.json": streets, "useful.json": { dataDate: data.useful.osm3s?.timestamp_osm_base ?? date, places } };
  if (antennas) files["antennas.json"] = antennas;
  const mapKey = mapId(name, center);
  return {
    id: mapKey, tiles: made, streets: streets.streets.length, crossings: streets.crossings.length, places: places.length,
    files: Object.entries(files).map(([n, v]) => [n, zlibSync(strToU8(JSON.stringify(v)), { level: 9 })]),
    metadata: {
      name, format: "pbf", type: "baselayer", version: "1", minzoom: String(MINZOOM), maxzoom: String(MAXZOOM),
      bounds: bounds.join(","), center: `${center[0]},${center[1]},12`, attribution: "© OpenStreetMap contributors",
      json: JSON.stringify({ vector_layers: layers.map((l) => ({ id: l, fields: { class: "String", name: "String", ref: "String" }, minzoom: MINZOOM, maxzoom: MAXZOOM })) }),
      dia_version: "1", dia_id: mapKey, dia_date: date,
    },
  };
}

/** Writes the SQLite file. `SQL` is sql.js, already started. */
export function write(SQL, map) {
  const db = new SQL.Database();
  db.run(`CREATE TABLE metadata(name TEXT, value TEXT);
    CREATE TABLE tiles(zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB);
    CREATE UNIQUE INDEX tile_index ON tiles(zoom_level, tile_column, tile_row);
    CREATE TABLE files(name TEXT PRIMARY KEY, data BLOB);
    BEGIN;`);
  const fill = (sql, rows) => { const s = db.prepare(sql); for (const r of rows) s.run(r); s.free(); };
  fill("INSERT INTO metadata VALUES(?,?)", Object.entries(map.metadata));
  fill("INSERT INTO tiles VALUES(?,?,?,?)", map.tiles);
  fill("INSERT INTO files VALUES(?,?)", map.files);
  db.run("COMMIT; VACUUM;");
  const bytes = db.export();
  db.close();
  return bytes;
}
