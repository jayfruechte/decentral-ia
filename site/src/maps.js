import { AttributionControl, GeolocateControl, Map as Atlas, NavigationControl, Popup, setWorkerUrl } from "maplibre-gl";
import workerUrl from "maplibre-gl/dist/maplibre-gl-worker.mjs?url";
import "maplibre-gl/dist/maplibre-gl.css";
import { antennas as read, file, NODES, SOURCE } from "./nodes.js";
setWorkerUrl(workerUrl);

const $ = (id) => document.getElementById(id);
const MOST = 2600; // square kilometers, about one US county
const PURPLE = "#6a5a8c";
let list = null, taken = null, making = false, named = false;

// Without WebGL there's no map to look at, but a searched place still gets a box around it.
let map = null, spot = null;
try {
  map = new Atlas({ container: "map", style: "https://tiles.openfreemap.org/styles/liberty", center: [-93.625, 41.59], zoom: 9.4, attributionControl: false, dragRotate: false, hash: true });
  map.addControl(new AttributionControl({ compact: false }), "bottom-right");
  map.addControl(new NavigationControl({ showCompass: false }), "top-right");
  map.addControl(new GeolocateControl({ fitBoundsOptions: { maxZoom: 11 } }), "top-right");
} catch (e) {
  console.error("map", e);
  map = null;
  $("frame").hidden = true;
  $("map").textContent = "This browser can't draw the map. Find a place by name instead, and you'll get about 20 miles around it.";
  $("map").classList.add("none");
}

const three = (n) => Math.round(n * 1000) / 1000;
function box() {
  if (!map) {
    const [lon, lat] = spot, high = 0.145, wide = Math.min(1.4, high / Math.cos((lat * Math.PI) / 180));
    return [lon - wide, lat - high, lon + wide, lat + high].map(three);
  }
  const frame = $("frame").getBoundingClientRect(), stage = $("map").getBoundingClientRect();
  const nw = map.unproject([frame.left - stage.left, frame.top - stage.top]), se = map.unproject([frame.right - stage.left, frame.bottom - stage.top]);
  const turn = Math.round((nw.lng + se.lng) / 2 / 360) * 360;
  return [nw.lng - turn, se.lat, se.lng - turn, nw.lat].map(three);
}
const crosses = ([w, , e]) => w < -180 || e > 180;
function size([w, s, e, n]) {
  const high = (n - s) * 111.32, wide = (e - w) * 111.32 * Math.cos(((n + s) / 2) * Math.PI / 180);
  return { high, wide, area: high * wide };
}
const inside = (b) => (list ? file(list, b, taken).antennas.length : 0);

function look() {
  if (!map && !spot) {
    $("size").textContent = "Find a place first.";
    if (list) $("nodes").textContent = `${list.length.toLocaleString()} radios on ${SOURCE} right now.`;
    return;
  }
  const b = box(), { high, wide, area } = size(b);
  const problem = crosses(b) ? "The box crosses the 180° line. Move it to one side."
    : area > MOST || b[2] - b[0] > 3 || b[3] - b[1] > 3 ? "Too big for one map. Zoom in to about one county."
    : Math.abs(b[1]) > 84 || Math.abs(b[3]) > 84 ? "That's too close to the pole." : "";
  $("frame").classList.toggle("bad", !!problem);
  $("size").classList.toggle("bad", !!problem);
  const n = (v) => v.toLocaleString(undefined, { maximumFractionDigits: v < 10 ? 1 : 0 });
  $("size").textContent = problem || `The box is ${n(wide / 1.609)} by ${n(high / 1.609)} miles (${n(wide)} by ${n(high)} km).`;
  $("make").disabled = !!problem || making;
  if (list) {
    const here = problem ? null : inside(b);
    $("nodes").textContent = here === null ? `${list.length.toLocaleString()} radios on ${SOURCE} right now.`
      : here ? `${here.toLocaleString()} listed in this box on ${SOURCE} right now.` : `None listed in this box on ${SOURCE} right now.`;
  }
}
for (const moment of ["move", "resize", "load"]) map?.on(moment, look);
map?.on("error", (e) => console.error(e.error));
look();

function draw() {
  if (!map || !list || !map.isStyleLoaded() || map.getSource("known")) return;
  const names = map.getStyle().layers.find((l) => l.layout?.["text-font"])?.layout["text-font"] ?? ["Noto Sans Regular"];
  map.addSource("known", { type: "geojson", cluster: true, clusterRadius: 38, clusterMaxZoom: 12, data: { type: "FeatureCollection", features:
    list.map((a, i) => ({ type: "Feature", properties: { i, short: a.short, relay: !!a.relay }, geometry: { type: "Point", coordinates: [a.lon, a.lat] } })) } });
  const many = ["has", "point_count"];
  map.addLayer({ id: "known", type: "circle", source: "known", paint: {
    "circle-color": ["case", many, PURPLE, "#fff"], "circle-stroke-color": ["case", many, "#fff", PURPLE],
    "circle-stroke-width": ["case", ["==", ["get", "relay"], true], 4, 2.5], "circle-radius": ["case", many, ["step", ["get", "point_count"], 13, 25, 17, 250, 22], 7] } });
  map.addLayer({ id: "known-name", type: "symbol", source: "known", layout: { "text-font": names, "text-size": 12,
    "text-field": ["case", many, ["to-string", ["get", "point_count_abbreviated"]], ["get", "short"]],
    "text-offset": ["case", many, ["literal", [0, 0]], ["literal", [0, 1.4]]] },
    paint: { "text-color": ["case", many, "#fff", "#4a3d66"], "text-halo-color": ["case", many, PURPLE, "#fff"], "text-halo-width": 1.2 } });
  map.on("click", "known", (e) => {
    const { properties: p, geometry: g } = e.features[0];
    if (p.cluster_id != null) return map.getSource("known").getClusterExpansionZoom(p.cluster_id).then((zoom) => map.easeTo({ center: g.coordinates, zoom }));
    const a = list[p.i], body = document.createElement("div"), add = (tag, text) => body.appendChild(Object.assign(document.createElement(tag), { textContent: text }));
    add("b", a.name || "Radio !" + a.id.toString(16).padStart(8, "0"));
    if (a.relay) add("p", "Set up to pass messages along");
    add("p", !a.within ? "It doesn't say how exact this is" : a.within <= 25 ? "Exact location" : `Within about ${(a.within / 1609.344).toFixed(1)} miles`);
    if (a.heard) add("p", "Last heard " + new Date(a.heard * 1000).toLocaleString([], { dateStyle: "medium", timeStyle: "short" }));
    new Popup().setLngLat(g.coordinates).setDOMContent(body).addTo(map);
  });
  map.on("mouseenter", "known", () => (map.getCanvas().style.cursor = "pointer"));
  map.on("mouseleave", "known", () => (map.getCanvas().style.cursor = ""));
}
map?.on("idle", draw);

async function getNodes() {
  try {
    const reply = await fetch(NODES, { signal: AbortSignal.timeout(60_000) });
    if (!reply.ok) throw Error(reply.status);
    const found = read(await reply.json());
    if (!found.length) throw Error("empty");
    [list, taken] = [found, new Date()];
    draw();
    look();
  } catch (e) {
    console.error("nodes", e);
    $("antennas").checked = false;
    $("antennas").disabled = true;
    $("nodes").textContent = "The public list isn't answering this page. You can make the map without it, or add it yourself:";
    $("byhand").hidden = false;
  }
}
getNodes();

// Some browsers can open the list but not let this page read it.
$("nodefile").addEventListener("change", async () => {
  const picked = $("nodefile").files[0];
  if (!picked) return;
  try {
    const found = read(JSON.parse(await picked.text()));
    if (!found.length) throw Error("empty");
    [list, taken] = [found, new Date(Math.min(Date.now(), picked.lastModified))];
    $("byhand").hidden = true;
    $("antennas").disabled = false;
    $("antennas").checked = true;
    draw();
    look();
  } catch {
    $("nodes").textContent = "That file isn't the list. Save the page that opens as nodes.json, then choose it:";
  }
});

/** Coordinates as typed, or the first place a public search finds. */
async function find(text) {
  const typed = text.match(/^\s*(-?\d{1,2}(?:\.\d+)?)\s*[, ]\s*(-?\d{1,3}(?:\.\d+)?)\s*$/);
  if (typed && Math.abs(typed[1]) <= 84 && Math.abs(typed[2]) <= 180) return { lat: Number(typed[1]), lon: Number(typed[2]), name: "" };
  const ask = async (url) => {
    const reply = await fetch(url, { signal: AbortSignal.timeout(15_000) });
    if (!reply.ok) throw Error(reply.status);
    return reply.json();
  };
  try {
    const [p] = await ask("https://nominatim.openstreetmap.org/search?" + new URLSearchParams({ q: text, format: "jsonv2", limit: "1" }));
    return p && { lat: Number(p.lat), lon: Number(p.lon), name: p.name || text };
  } catch {
    const [p] = (await ask("https://photon.komoot.io/api/?" + new URLSearchParams({ q: text, limit: "1" }))).features;
    return p && { lon: p.geometry.coordinates[0], lat: p.geometry.coordinates[1], name: p.properties.name || text };
  }
}

$("name").addEventListener("input", () => (named = !!$("name").value.trim()));
$("find").addEventListener("submit", async (e) => {
  e.preventDefault();
  const text = $("query").value.trim();
  if (!text) return;
  const status = $("status");
  status.textContent = "";
  try {
    const place = await find(text);
    if (!place) return say("Nothing found. Try the town and country.", true);
    if (!named && place.name) $("name").value = place.name.slice(0, 60);
    spot = [place.lon, place.lat];
    map ? map.jumpTo({ center: spot, zoom: 10.6 }) : look();
  } catch {
    say(map ? "The search isn't answering. You can still move the map by hand." : "The search isn't answering. Try coordinates, such as 41.59, -93.62.", true);
  }
});

function say(text, bad) {
  $("status").replaceChildren(Object.assign(document.createElement("p"), { textContent: text, className: bad ? "bad" : "" }));
}

$("make").addEventListener("click", () => {
  const bounds = box(), center = [three((bounds[0] + bounds[2]) / 2), three((bounds[1] + bounds[3]) / 2)];
  const name = $("name").value.replace(/\s+/g, " ").trim().slice(0, 60) || "My map";
  const known = $("antennas").checked && list ? file(list, bounds, taken) : null;
  making = true;
  look();
  say("Starting…");
  const bar = document.createElement("progress");
  bar.setAttribute("aria-label", "Progress");
  $("status").append(bar);
  const worker = new Worker(new URL("./worker.js", import.meta.url), { type: "module" });
  const finish = () => { worker.terminate(); making = false; look(); };
  worker.onerror = () => { finish(); say("This browser ran out of room. Try a smaller box.", true); };
  worker.onmessage = ({ data }) => {
    if (data.text) { $("status").firstChild.textContent = data.text; bar.value = data.part; return; }
    finish();
    if (data.problem) return say(data.problem, true);
    const link = Object.assign(document.createElement("a"), { className: "button", download: data.id + ".diamap", href: URL.createObjectURL(new Blob([data.bytes], { type: "application/octet-stream" })) });
    const mb = (data.bytes.length / 1e6).toFixed(1);
    link.textContent = `Download ${name} (${mb} MB)`;
    say(`Your map is ready: ${data.streets.toLocaleString()} streets, ${data.places.toLocaleString()} useful places` + (known ? ` and ${known.antennas.length.toLocaleString()} known antennas.` : "."));
    const steps = document.createElement("ol");
    for (const t of ["Download the file.", "iPhone: open it from Files with Decentral IA. Desktop: choose Maps, then add the file.", "Set it as home if you live there."])
      steps.append(Object.assign(document.createElement("li"), { textContent: t }));
    $("status").append(link, steps);
    link.focus({ preventScroll: true });
  };
  worker.postMessage({ name, bounds, center, antennas: known });
});
