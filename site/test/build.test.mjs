import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join as path } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import initSqlJs from "sql.js";
import { gunzipSync, strFromU8, unzlibSync } from "fflate";
import { area, build, label, mapId, project, sea, useful, write } from "../src/build.js";
import { antennas, file } from "../src/nodes.js";
import { bounds, center, data } from "./town.mjs";
import { readFileSync } from "node:fs";

const SQL = await initSqlJs();
const rows = (db, sql) => db.exec(sql)[0]?.values ?? [];

/** Reads a tile back: each layer's features as text, in no particular order. */
function open(gz) {
  const bytes = gunzipSync(gz), out = {};
  function* fields(b) {
    for (let i = 0; i < b.length; ) {
      const int = () => { let n = 0, s = 0, c; do { c = b[i++]; n += (c & 127) * 2 ** s; s += 7; } while (c & 128); return n; };
      const k = int();
      if ((k & 7) === 2) { const n = int(); yield [k >> 3, b.subarray(i, (i += n))]; } else yield [k >> 3, int()];
    }
  }
  const ints = (b) => { const l = []; for (let i = 0; i < b.length; ) { let n = 0, s = 0, c; do { c = b[i++]; n += (c & 127) * 2 ** s; s += 7; } while (c & 128); l.push(n); } return l; };
  for (const [, layer] of fields(bytes)) {
    const f = [...fields(layer)], get = (n) => f.filter(([k]) => k === n).map(([, v]) => v);
    const keys = get(3).map((v) => strFromU8(v)), values = get(4).map((v) => strFromU8([...fields(v)][0][1]));
    out[strFromU8(get(1)[0])] = get(2).map((feature) => {
      const p = Object.fromEntries(fields(feature)), t = ints(p[2]), tags = [];
      for (let i = 0; i < t.length; i += 2) tags.push(keys[t[i]] + "=" + values[t[i + 1]]);
      return { kind: p[3], tags: tags.join(), size: ints(p[4]).length };
    }).sort((a, b) => (a.tags + a.size < b.tags + b.size ? -1 : 1));
  }
  return out;
}

test("makes the same map as tools/map/build.py", () => {
  const work = mkdtempSync(path(tmpdir(), "maker-")), tools = path(work, "tools/map");
  const from = fileURLToPath(new URL("../../tools/map/", import.meta.url));
  mkdirSync(path(tools, "build/town"), { recursive: true });
  cpSync(from + "build.py", tools + "/build.py");
  writeFileSync(tools + "/regions.json", JSON.stringify({ town: { name: "Example", bounds, center } }));
  for (const [name, body] of Object.entries({ "roads-a": data.roads, areas: data.areas, places: data.places, useful: data.useful }))
    writeFileSync(`${tools}/build/town/${name}.json`, JSON.stringify(body));
  execFileSync("python3", ["build.py", "town"], { cwd: tools });
  const theirs = new SQL.Database(readFileSync(tools + "/out/town.diamap"));
  const ours = new SQL.Database(write(SQL, build({ name: "Example", bounds, center, data })));
  const read = (db) => new Map(rows(db, "SELECT zoom_level, tile_column, tile_row, tile_data FROM tiles").map(([z, x, y, d]) => [[z, x, y].join("/"), open(d)]));
  const a = read(ours), b = read(theirs);
  assert.ok(b.size > 20);
  assert.deepEqual([...a.keys()], [...b.keys()]);
  const kinds = (t) => Object.fromEntries(Object.entries(t).map(([k, v]) => [k, v.map((f) => f.kind + f.tags)]));
  for (const [key, tile] of b) assert.deepEqual(kinds(a.get(key)), kinds(tile), key);
  // Lines can be joined from either end, so only shapes that don't depend on that are compared point for point.
  for (const [key, tile] of b) for (const l of ["water", "park", "place", "poi"]) assert.deepEqual(a.get(key)[l], tile[l], key + l);
  const file = (db, n) => JSON.parse(strFromU8(unzlibSync(rows(db, `SELECT data FROM files WHERE name='${n}'`)[0][0])));
  const corners = (s) => s.crossings.map(([i, j, y, x]) => [s.streets[i], s.streets[j]].sort().join() + y + "," + x).sort();
  assert.equal(corners(file(ours, "streets.json")).length, 100);
  assert.deepEqual(corners(file(ours, "streets.json")), corners(file(theirs, "streets.json")));
  assert.deepEqual(file(ours, "useful.json"), file(theirs, "useful.json"));
  const facts = (db) => Object.fromEntries(rows(db, "SELECT name, value FROM metadata"));
  const { dia_id, json, ...mine } = facts(ours), { dia_id: _, json: __, ...python } = facts(theirs);
  assert.deepEqual(mine, python);
});

const box = [0, 0, 1, 1], whole = () => { const [x0, y0] = project(0, 1), [x1, y1] = project(1, 0); return (x1 - x0) * (y1 - y0); };
const coast = (...points) => points.map(([lon, lat]) => project(lon, lat));
const size = (shapes) => shapes.reduce((sum, rings) => sum + rings.reduce((s, r) => s + area(r), 0), 0) / whole();
const near = (a, b) => assert.ok(Math.abs(a - b) < 0.002, `${a} is not ${b}`);

test("the sea is on the right of a coastline", () => {
  near(size(sea([coast([0.25, -1], [0.25, 2])], box)), 0.75); // north, so water to the east
  near(size(sea([coast([0.25, 2], [0.25, -1])], box)), 0.25);
  assert.deepEqual(sea([], box), []);
});
test("islands, ponds, bays and two coasts", () => {
  const island = coast([0.4, 0.4], [0.6, 0.4], [0.6, 0.6], [0.4, 0.6], [0.4, 0.4]);
  near(size(sea([island], box)), 0.96);
  near(size(sea([[...island].reverse()], box)), 0.04);
  const both = sea([coast([0.25, -1], [0.25, 2]), island], box);
  assert.equal(both.length, 1);
  near(size(both), 0.71);
  // A strait between two shores, then the same in pieces that need joining.
  near(size(sea([coast([0.3, -1], [0.3, 2]), coast([0.7, 2], [0.7, -1])], box)), 0.4);
  near(size(sea([coast([0.3, 0.5], [0.3, 2]), coast([0.3, -1], [0.3, 0.5]), coast([0.7, 2], [0.7, -1])], box)), 0.4);
  // A cape that comes in and leaves by the same side, and an island cut by the edge.
  near(size(sea([coast([-1, 0.2], [0.5, 0.2], [0.5, 0.8], [-1, 0.8])], box)), 0.7);
  near(size(sea([coast([0.8, 0.4], [1.5, 0.4], [1.5, 0.6], [0.8, 0.6], [0.8, 0.4])], box)), 0.96);
});

test("names", () => {
  assert.equal(label({ name: "Αθήνα" }), "Αθήνα");
  assert.equal(label({ name: "東京" }), "東京");
  assert.equal(label({ name: "ᠮᠣᠩᠭᠣᠯ", "name:en": "Mongolia" }), "Mongolia");
  assert.equal(label({ name: "ᠮᠣᠩᠭᠣᠯ" }), "");
  assert.equal(mapId("São Paulo", [-46.63, -23.55]), "sao-paulo-235s466w");
  assert.equal(mapId("東京", [139.69, 35.68]), "map-357n1397e");
  for (const id of [mapId("x".repeat(90), [-179.9, -84.9]), mapId("--", [0, 0])]) assert.match(id, /^[a-z0-9][a-z0-9-]{0,39}$/);
});

test("known antennas", () => {
  const n = { longName: "Example\u0007 relay", shortName: "RLYXX", latitude: 420300000, longitude: -936200000, role: "ROUTER", precision: 14, seenBy: { a: 5, b: 9 } };
  const list = antennas({ 7: n, 8: { ...n, role: "TRACKER" }, 9: { ...n, latitude: 0, longitude: 0 }, x: n, 10: { ...n, latitude: 0, role: "CLIENT", precision: 0, seenBy: null } });
  assert.deepEqual(list, [
    { id: 7, name: "Example relay", short: "RLYX", lat: 42.03, lon: -93.62, within: 1459.1, relay: true, heard: 9 },
    { id: 10, name: "Example relay", short: "RLYX", lat: 0, lon: -93.62 },
  ]);
  assert.equal(file(list, [-94, 41, -93, 43]).antennas.length, 1);
});

test("a tap that's also something else is still drinking water", () => {
  const tap = (amenity, i) => ({ type: "node", lat: i, lon: 1, tags: { man_made: "water_tap", drinking_water: "yes", ...(amenity && { amenity }) } });
  assert.deepEqual(useful(["lavoir", "fountain", undefined].map(tap)).map((p) => p.kind), Array(3).fill("drinking_water"));
});
test("no land jumps across the 180° line", () => {
  const world = JSON.parse(readFileSync(new URL("../../desktop/data/world.json", import.meta.url)));
  const jumps = (ring) => ring.filter((p, i) => i && Math.abs(p[0] - ring[i - 1][0]) > 180).length;
  // Antarctica goes all the way around, so its two edges each jump once.
  assert.deepEqual(world.features[0].geometry.coordinates.map((rings) => rings.map(jumps)).filter((r) => r.some(Boolean)), [[1, 1]]);
});
