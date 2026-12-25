import assert from "node:assert/strict";
import test from "node:test";
import { areaLabel, closed, geometry } from "../web/src/areas.ts";

test("lines stay open until closed, with the same points as storage", () => {
  const points = [
    [0, 0],
    [0.001, 0],
    [0.001, 0.001],
    [0, 0.001],
  ];
  assert.equal(geometry(points).type, "LineString");
  assert.equal(areaLabel(points), "");
  points.push(points[0]);
  assert.equal(geometry(points).type, "Polygon");
  assert.equal(
    areaLabel(points, [
      { lon: 0.0001, lat: 0.0001 },
      { lon: null, lat: null },
      { lon: 3, lat: 4 },
    ]),
    "3.1 acres · 1 report inside",
  );
  assert.equal(areaLabel(points.reverse()), "3.1 acres");
});
test("crossed or flat rings do not claim size or report count", () => {
  assert.equal(
    closed([
      [0, 0],
      [1, 1],
      [0, 0],
    ]),
    false,
  );
  assert.equal(
    areaLabel(
      [
        [0, 0],
        [1, 1],
        [2, 2],
        [0, 0],
      ],
      [],
    ),
    "No enclosed area",
  );
  assert.match(
    areaLabel(
      [
        [0, 0],
        [1, 1],
        [1, 0],
        [0, 1],
        [0, 0],
      ],
      [],
    ),
    /^Sides cross/,
  );
});
test("a notch excludes reports inside the bounding box", () => {
  assert.match(
    areaLabel(
      [
        [0, 0],
        [2, 0],
        [2, 1],
        [1, 1],
        [1, 2],
        [0, 2],
        [0, 0],
      ],
      [{ lon: 1.5, lat: 1.5 }],
    ),
    /0 reports inside/,
  );
});
