// Writes the plain world outline both apps show where no detailed map is installed.
//   npm install --no-save world-atlas@2 us-atlas@3 topojson-client@3 && node tools/map/world.mjs
// Country shapes are Natural Earth's, and state lines come from the US Census Bureau. Both are public domain.
import { readFileSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { feature, mesh } from "topojson-client";

const require = createRequire(import.meta.url);
const read = (name) => JSON.parse(readFileSync(require.resolve(name)));
const world = read("world-atlas/countries-50m.json");
const states = read("us-atlas/states-10m.json");
const round = (p) => p.map((n) => Math.round(n * 100) / 100);

/** Rounds to about a kilometer and drops points that land on the one before. */
function tidy(points) {
  return points.map(round).filter((p, i, all) => !i || p[0] !== all[i - 1][0] || p[1] !== all[i - 1][1]);
}
const area = (ring) => Math.abs(ring.reduce((sum, a, i) => {
  const b = ring[(i + 1) % ring.length];
  return sum + a[0] * b[1] - b[0] * a[1];
}, 0)) / 2;

const jumps = (ring) => ring.filter((p, i) => i && Math.abs(p[0] - ring[i - 1][0]) > 180).length;
/** Follows a shape on past 180° instead of jumping to the other side of the world. */
function unroll(ring) {
  let turn = 0;
  return ring.map(([x, y], i) => {
    if (i && Math.abs(x - ring[i - 1][0]) > 180) turn += x < ring[i - 1][0] ? 360 : -360;
    return [x + turn, y];
  });
}
/** The part of a shape on one side of a line of longitude. */
function side(ring, at, east) {
  const keeps = (p) => (east ? p[0] >= at : p[0] <= at), out = [];
  ring.slice(1).forEach((b, i) => {
    const a = ring[i];
    if (keeps(a) !== keeps(b)) out.push([at, a[1] + ((b[1] - a[1]) * (at - a[0])) / (b[0] - a[0])]);
    if (keeps(b)) out.push(b);
  });
  return out.length > 2 ? tidy([...out, out[0]]) : [];
}
/** Cuts a shape that crosses the 180° line in two. Left whole, it would be filled right across the map. */
function cut(rings) {
  // An odd number of jumps goes around a pole. Antarctica's shape already allows for that.
  if (rings.length > 1 || !jumps(rings[0]) || jumps(rings[0]) % 2) return [rings];
  const ring = unroll(rings[0]), at = Math.max(...ring.map((p) => p[0])) > 180 ? 180 : -180;
  return [side(ring, at, false), side(ring, at, true)].filter((r) => r.length > 3)
    .map((r) => {
      const xs = r.map((p) => p[0]), back = Math.max(...xs) > 180 ? -360 : Math.min(...xs) < -180 ? 360 : 0;
      return [r.map(([x, y]) => round([x + back, y]))];
    });
}

/** Halfway across, brought back onto the map if that's past 180°. */
function middle(xs) {
  const x = (Math.min(...xs) + Math.max(...xs)) / 2;
  return x > 180 ? x - 360 : x < -180 ? x + 360 : x;
}

const features = [];
const land = [];
for (const country of feature(world, world.objects.countries).features) {
  const { type, coordinates } = country.geometry;
  const polygons = (type === "Polygon" ? [coordinates] : coordinates)
    .map((rings) => rings.map(tidy).filter((r) => r.length > 3))
    .filter((rings) => rings.length);
  if (!polygons.length) continue;
  land.push(...polygons.flatMap(cut));
  const biggest = polygons.map((p) => (jumps(p[0]) % 2 ? p[0] : unroll(p[0]))).sort((a, b) => area(b) - area(a))[0];
  const xs = biggest.map((p) => p[0]), ys = biggest.map((p) => p[1]);
  features.push({
    type: "Feature",
    // Bigger countries get their names first.
    properties: { k: "country", name: country.properties.name, size: Math.round(area(biggest)) },
    geometry: { type: "Point", coordinates: round([middle(xs), (Math.min(...ys) + Math.max(...ys)) / 2]) },
  });
}
const shape = (k, geometry) => ({ type: "Feature", properties: { k }, geometry });
const lines = (topology, object) => mesh(topology, object, (a, b) => a !== b).coordinates.map(tidy).filter((l) => l.length > 1);
features.unshift(
  shape("land", { type: "MultiPolygon", coordinates: land }),
  shape("border", { type: "MultiLineString", coordinates: lines(world, world.objects.countries) }),
  shape("state", { type: "MultiLineString", coordinates: lines(states, states.objects.states) }),
);
const text = JSON.stringify({ type: "FeatureCollection", features });
for (const path of ["../../desktop/data/world.json", "../../ios/App/Resources/Map/world.json"])
  writeFileSync(new URL(path, import.meta.url), text);
console.log(features.length, "features,", Math.round(text.length / 1000), "KB");
