import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { contents, kind, maker, place, verdict } from "../web/src/layers.ts";

const { accept } = JSON.parse(
  readFileSync(
    new URL(
      "../../docs/message-format/shared-layers-vectors.json",
      import.meta.url,
    ),
    "utf8",
  ),
);
const items = accept[0].content.items;

test("says what's in a layer", () => {
  assert.deepEqual(items.map(kind), ["Note", "Line", "Area"]);
  assert.equal(contents(items), "1 note, 1 line, 1 area");
  assert.equal(contents([items[0], items[0]]), "2 notes");
  assert.deepEqual(place([41600000, -93625000]), [-93.625, 41.6]);
});

test("names only contacts, and says so when a key is revoked", () => {
  const l = { pk: "0123456789abcdef".repeat(4), signer: null, revoked: false };
  assert.match(maker(l), /not in Contacts · 0123 4567 89ab cdef$/);
  assert.equal(maker({ ...l, signer: "Ann" }), "From Ann");
  assert.match(maker({ ...l, signer: "Ann", revoked: true }), /revoked · Ann/);
  assert.match(verdict({ ...l, state: "older" }), /newer one/);
});
