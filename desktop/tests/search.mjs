import assert from "node:assert/strict";
import test from "node:test";
import { reportSearch } from "../web/src/search.ts";

const report = Object.freeze({
  kind: "ROAD",
  body: "#ROAD NOLOC | Café entrance",
  detail: "Café entrance",
  location: "NOLOC",
  callsign: "North_7",
  review: "West door clear",
  signer: "NotForSearch",
});
const matches = (query) => reportSearch(query, () => "Road closure")(report);

test("terms may span fields and appear in any order", () => {
  assert.ok(matches("  west   NORTH_7\tclosure  "));
  assert.ok(matches("entrance cafe\u0301"));
  assert.ok(matches(" #road noloc "));
  assert.equal(matches("West North_7 missing"), false);
});
test("blank search matches all and technical metadata stays out", () => {
  assert.ok(matches("  "));
  assert.equal(matches("NotForSearch"), false);
  assert.equal(matches("undefined"), false);
});
