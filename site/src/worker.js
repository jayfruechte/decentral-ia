// Downloads the map data and builds the file, away from the page so it stays quick.
import initSqlJs from "sql.js";
import wasm from "sql.js/dist/sql-wasm.wasm?url";
import { build, queries, write } from "./build.js";

const SERVERS = ["https://overpass-api.de/api/interpreter", "https://overpass.private.coffee/api/interpreter"];
const MOST = 90_000;
class Problem extends Error {}
const wait = (s) => new Promise((done) => setTimeout(done, s * 1000));

async function ask(query, note) {
  let limited = false;
  for (let i = 0; i < 5; i++) {
    if (i) { note(i); await wait(i * 5); }
    try {
      const reply = await fetch(SERVERS[i % SERVERS.length], { method: "POST", body: new URLSearchParams({ data: query }), signal: AbortSignal.timeout(150_000) });
      limited = reply.status === 429 || reply.status === 504;
      if (!reply.ok) continue;
      const data = await reply.json();
      // The server says so here when it ran out of time partway through.
      if (Array.isArray(data.elements) && !data.remark) return data;
    } catch { /* try again */ }
  }
  throw new Problem(limited ? "The public map server is busy. Wait a few minutes, then try again." : "The public map server didn't answer. Check your connection, then try again. A smaller box can also help.");
}

self.onmessage = async ({ data: job }) => {
  const say = (text, part) => self.postMessage({ text, part });
  try {
    const q = queries(job.bounds), data = {};
    say("Checking how much there is to download…", 0.02);
    const count = await ask(q.count, () => say("The map server is busy. Trying again…", 0.02));
    const roads = Number(count.elements[0]?.tags?.ways ?? 0);
    if (roads > MOST) throw new Problem("There are too many streets in that box. Zoom in and try again.");
    const steps = [["roads", "Downloading streets…", 0.05], ["areas", "Downloading water and parks…", 0.35], ["places", "Downloading place names…", 0.5], ["useful", "Downloading hospitals and other useful places…", 0.55]];
    for (const [key, text, part] of steps) {
      say(text, part);
      data[key] = await ask(q[key], () => say("The map server is busy. Trying again…", part));
    }
    say("Drawing the map…", 0.6);
    const map = build({ ...job, data }, (done) => say("Drawing the map…", 0.6 + done * 0.35));
    if (!map.tiles.length) throw new Problem("There's nothing mapped in that box. Try somewhere with streets.");
    say("Packing the file…", 0.96);
    const bytes = write(await initSqlJs({ locateFile: () => wasm }), map);
    self.postMessage({ bytes, id: map.id, streets: map.streets, places: map.places }, [bytes.buffer]);
  } catch (e) {
    if (!(e instanceof Problem)) console.error(e);
    self.postMessage({ problem: e instanceof Problem ? e.message : "Something went wrong while drawing the map. Try a smaller box." });
  }
};
