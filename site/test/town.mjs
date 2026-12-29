// A made-up town, in the shape Overpass answers with.
export const bounds = [10.0, 50.0, 10.12, 50.08], center = [10.06, 50.04];
const stamp = { timestamp_osm_base: "2026-01-02T03:04:05Z" };
const answer = (elements) => ({ osm3s: stamp, elements });
let next = 1;
const way = (tags, points) => ({ type: "way", id: next++, tags, nodes: points.map((p) => p[2] ?? next++), geometry: points.map(([lon, lat]) => ({ lon, lat })) });
const node = (i, j) => [10.01 + i * 0.01, 50.01 + j * 0.006, 1_000_000 + i * 100 + j];

export const roads = answer([]);
const kinds = ["primary", "residential", "tertiary", "unclassified"];
for (let i = 0; i < 10; i++) {
  // In two halves, so there's something to join.
  const tags = { highway: kinds[i % 4], name: `${i} Street`, ...(i % 4 ? {} : { ref: `A${i};B` }) };
  roads.elements.push(way(tags, [0, 1, 2, 3, 4].map((j) => node(i, j))), way(tags, [4, 5, 6, 7, 8, 9].map((j) => node(i, j))));
  roads.elements.push(way({ highway: "residential", name: `Avenue ${i}` }, [...Array(10).keys()].map((k) => node(k, i))));
}
const box = (x, y, w, h) => [[x, y], [x + w, y], [x + w, y + h], [x, y + h], [x, y]];
export const areas = answer([
  way({ natural: "water", name: "Pond" }, box(10.02, 50.02, 0.01, 0.01)), way({ leisure: "park", name: "Green" }, box(10.05, 50.05, 0.02, 0.01)),
  way({ waterway: "river", name: "Long River" }, [[9.95, 50.03], [10.06, 50.045], [10.2, 50.03]]), way({ railway: "rail" }, [[10.0, 50.0], [10.12, 50.08]]),
  { type: "relation", id: 9, tags: { natural: "water", name: "Lake" }, members: [
    { type: "way", role: "outer", geometry: box(10.08, 50.02, 0.02, 0.02).map(([lon, lat]) => ({ lon, lat })) },
    { type: "way", role: "inner", geometry: box(10.085, 50.025, 0.005, 0.005).map(([lon, lat]) => ({ lon, lat })) }] },
]);
export const places = answer([
  { type: "node", id: 1, lat: 50.04, lon: 10.06, tags: { place: "town", name: "Example" } },
  { type: "way", id: 2, center: { lat: 50.05, lon: 10.07 }, tags: { amenity: "hospital", name: "Example Hospital" } },
]);
export const useful = answer([
  { type: "node", id: 6, lat: 50.02, lon: 10.02, tags: { man_made: "water_tap", drinking_water: "yes", amenity: "lavoir" } },
  { type: "way", id: 2, center: { lat: 50.05, lon: 10.07 }, tags: { amenity: "hospital", name: "Example Hospital", phone: "+49 1 23;x", "addr:street": "1 Street", "addr:housenumber": "5" } },
  { type: "node", id: 3, lat: 50.0501, lon: 10.0701, tags: { healthcare: "hospital" } },
  { type: "node", id: 4, lat: 50.03, lon: 10.03, tags: { amenity: "drinking_water" } },
  { type: "node", id: 5, lat: 50.031, lon: 10.03, tags: { amenity: "library", name: "Books", access: "private" } },
]);
export const data = { roads, areas, places, useful };
