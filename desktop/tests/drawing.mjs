import assert from "node:assert/strict";
import test from "node:test";
import { areaLabel, closed } from "../web/src/areas.ts";
import {
  add,
  circle,
  comesBack,
  distance,
  dots,
  empty,
  radius,
  simplify,
  undo,
} from "../web/src/drawing.ts";

const here = [-93.62, 41.6];

test("undo takes back one point, or a whole stroke", () => {
  let d = add(add(empty, [here]), [
    [-93.61, 41.6],
    [-93.6, 41.6],
    [-93.6, 41.61],
  ]);
  assert.equal(d.points.length, 4);
  assert.deepEqual(dots(d), [here]);
  d = add(d, [here]);
  assert.ok(closed(d.points));
  assert.equal(add(d, [here]), d, "a finished area takes no more points");
  d = undo(undo(d));
  assert.deepEqual(d, { points: [here], steps: [1] });
  assert.deepEqual(undo(undo(d)), empty);
});

test("a drawing never passes 500 points", () => {
  const many = Array.from({ length: 600 }, (_, i) => [-93 - i / 1e4, 41]);
  assert.equal(add(add(empty, [here]), many).points.length, 500);
});

test("a circle is an area with the radius it was drawn with", () => {
  const mile = 1609.344 / 111320;
  const d = circle(here, [here[0], here[1] + mile / 2]);
  assert.ok(closed(d.points) && d.points.length <= 500);
  assert.equal(distance(radius(d.points)), "0.50 mi");
  assert.match(areaLabel(d.points), /^50[0-3] acres$/); // a true circle is 503
  // East to west it's as wide as it is tall.
  const wide =
    Math.max(...d.points.map((p) => p[0])) -
    Math.min(...d.points.map((p) => p[0]));
  assert.ok(Math.abs(wide * Math.cos((41.6 * Math.PI) / 180) - mile) < 1e-5);
  assert.deepEqual(undo(d), empty);
  assert.deepEqual(circle(here, here).points, [here], "no size yet");
});

test("other areas have no radius", () => {
  const ring = circle(here, [here[0], here[1] + 0.01]).points;
  assert.equal(radius(ring.slice(1)), undefined);
  assert.equal(radius(ring.map(([x, y]) => [x * 2, y])), undefined);
  assert.equal(radius([here, [-93, 41], [-93, 42], here]), undefined);
});

test("a stroke keeps its corners and drops the rest", () => {
  const stroke = [];
  for (let i = 0; i <= 100; i++) stroke.push([i, 0]);
  for (let i = 1; i <= 100; i++) stroke.push([100, i]);
  assert.deepEqual(simplify(stroke, 500), [0, 100, 200]);
  const loop = Array.from({ length: 5000 }, (_, i) => [
    i / 5,
    50 * Math.sin(i / 3),
  ]);
  const kept = simplify(loop, 40);
  assert.ok(kept.length > 1 && kept.length <= 40);
  assert.deepEqual([kept[0], kept.at(-1)], [0, 4999]);
  assert.deepEqual(simplify(stroke, 1), []);
  assert.deepEqual(simplify([[1, 1]], 9), []);
});

test("only a stroke that comes back makes an area", () => {
  const box = [
    [0, 0],
    [100, 0],
    [100, 100],
    [0, 12],
  ];
  assert.ok(comesBack(box));
  assert.ok(!comesBack([...box.slice(0, 3), [0, 60]]));
  assert.ok(
    !comesBack(box.map(([x, y]) => [x / 10, y / 10])),
    "a dot isn't an area",
  );
});
