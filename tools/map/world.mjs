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

const features = [];
const land = [];
for (const country of feature(world, world.objects.countries).features) {
  const { type, coordinates } = country.geometry;
  const polygons = (type === "Polygon" ? [coordinates] : coordinates)
    .map((rings) => rings.map(tidy).filter((r) => r.length > 3))
    .filter((rings) => rings.length);
  if (!polygons.length) continue;
  land.push(...polygons);
  const biggest = polygons.map((p) => p[0]).sort((a, b) => area(b) - area(a))[0];
  const xs = biggest.map((p) => p[0]), ys = biggest.map((p) => p[1]);
  features.push({
    type: "Feature",
    // Bigger countries get their names first.
    properties: { k: "country", name: country.properties.name, size: Math.round(area(biggest)) },
    geometry: { type: "Point", coordinates: round([(Math.min(...xs) + Math.max(...xs)) / 2, (Math.min(...ys) + Math.max(...ys)) / 2]) },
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
