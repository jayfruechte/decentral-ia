import test from "node:test";
import assert from "node:assert/strict";
import { atMoment, startTimeline } from "../web/src/timeline.ts";
test("shortest span reaching the oldest arrival up to a week", () => {
  for (const [age, h] of [
    [100, 1],
    [3600, 1],
    [3601, 6],
    [86400, 24],
    [900000, 168],
  ]) {
    assert.equal(startTimeline([{ created: 1 }], age + 1).hours, h);
  }
});
test("hearing, expiry and later count use arrival time and keep distress visible", () => {
  const arrived = { created: 5, expires: 10, expired: true };
  const later = { created: 15, observed: 1 };
  const urgent = { kind: "SOS", created: 20 };
  const rows = [arrived, later, urgent];
  assert.deepEqual(atMoment(rows, 4), { pins: [urgent], later: 2 });
  assert.deepEqual(atMoment(rows, 5), { pins: [arrived, urgent], later: 1 });
  assert.deepEqual(atMoment(rows, 10).pins, [arrived, urgent]);
  assert.deepEqual(atMoment(rows, 11).pins, [urgent]);
  assert.deepEqual(atMoment(rows, 15), { pins: [later, urgent], later: 0 });
});
