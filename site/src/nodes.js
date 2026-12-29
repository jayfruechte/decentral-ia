// Known antennas, from meshmap.net's public list of Meshtastic radios.
export const SOURCE = "meshmap.net";
export const NODES = "https://meshmap.net/nodes.json";

/** These follow a person, or asked not to be listed, so they aren't antennas to put on a map. */
const PERSONAL = new Set(["TRACKER", "TAK", "TAK_TRACKER", "CLIENT_HIDDEN", "LOST_AND_FOUND"]);
const RELAYS = new Set(["ROUTER", "ROUTER_CLIENT", "ROUTER_LATE", "REPEATER"]);
const clean = (text, most) => (typeof text === "string" ? [...text.replace(/[\p{Cc}\p{Cf}]/gu, "").trim()].slice(0, most).join("").trim() : "");

export function antennas(nodes) {
  const found = [];
  for (const [key, n] of Object.entries(nodes ?? {})) {
    const id = Number(key), lat = n?.latitude / 1e7, lon = n?.longitude / 1e7;
    if (!Number.isInteger(id) || id < 1 || id > 0xffffffff || !Number.isFinite(lat) || !Number.isFinite(lon)) continue;
    if (Math.abs(lat) > 90 || Math.abs(lon) > 180 || (!lat && !lon) || PERSONAL.has(n.role)) continue;
    const a = { id, name: clean(n.longName, 40), short: clean(n.shortName, 4), lat, lon };
    if (Number.isInteger(n.precision) && n.precision >= 1 && n.precision <= 32) a.within = Math.max(0.1, Math.round((2 ** (32 - n.precision) * 111320) / 2e6) / 10);
    if (RELAYS.has(n.role)) a.relay = true;
    const heard = Math.max(0, ...Object.values(n.seenBy ?? {}).filter(Number.isFinite));
    if (heard > 0) a.heard = Math.floor(heard);
    found.push(a);
  }
  return found;
}

/** The list that goes in a map file, for one box. */
export function file(list, [w, s, e, n], date = new Date()) {
  const inside = list.filter((a) => a.lon >= w && a.lon <= e && a.lat >= s && a.lat <= n).slice(0, 5000);
  return { source: SOURCE, date: date.toISOString().slice(0, 19) + "Z", antennas: inside };
}
