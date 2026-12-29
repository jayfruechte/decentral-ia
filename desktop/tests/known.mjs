import assert from "node:assert/strict";
import { test } from "node:test";
import { known, nearest } from "../web/src/known.ts";

const radio = (id, lat, lon) => ({ id, name: "R" + id, lat, lon });

test("the newest file wins, and your own radio beats both", () => {
  const old = { source: "a", date: "2026-01-01T00:00:00Z", antennas: [radio(1, 1, 1), radio(2, 1, 1), radio(3, 1, 1)] };
  const newer = { source: "b", date: "2026-06-01T00:00:00Z", antennas: [radio(2, 5, 5)] };
  const found = known([newer, null, old], [{ id: 3 }]);
  assert.deepEqual(found.map((a) => [a.id, a.source, a.lat]).sort(), [[1, "a", 1], [2, "b", 5]]);
});

test("closest first", () => {
  const list = [radio(1, 0, 10), radio(2, 0, 1), radio(3, 0, 5)];
  assert.deepEqual(nearest(list, [0, 0], 2).map((n) => n.a.id), [2, 3]);
});
