import assert from "node:assert/strict";
import { test } from "node:test";
import { age, ago, exact, howExact, old } from "../web/src/antenna.ts";

const now = 1_800_000_000;
const radio = { within: 0, placed: now - 60, heard: now, name: "A" };

test("not saying how exact it is isn't exact", () => {
  assert.ok(exact(radio));
  assert.ok(!exact({ ...radio, within: null }));
  assert.match(howExact({ ...radio, within: null }), /doesn't say/);
  assert.match(howExact({ ...radio, within: 2918 }), /within about 1\.8\d? mi/);
});

test("ages", () => {
  assert.equal(ago(now + 50, now), "just now");
  assert.equal(ago(now - 120, now), "2 minutes ago");
  assert.equal(ago(now - 5400, now), "2 hours ago");
  assert.equal(ago(now - 5 * 86400, now), "5 days ago");
  assert.equal(age(radio, now), "Location from just now");
  assert.match(age({ ...radio, placed: null }, now), /location age unknown/);
  assert.equal(
    age({ ...radio, placed: null, heard: null }, now),
    "Location age unknown",
  );
});

test("old or undated locations fade", () => {
  assert.ok(!old(radio, now));
  assert.ok(old({ ...radio, placed: now - 90000 }, now));
  assert.ok(old({ ...radio, placed: null, heard: null }, now));
});
