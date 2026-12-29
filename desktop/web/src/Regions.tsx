import { useEffect, useRef, useState } from "react";
import { Map as MapIcon, X } from "lucide-react";
import type { Map as Atlas, LayerSpecification } from "maplibre-gl";
import { api } from "./model";
import type { Place } from "./Places";
import type { KnownFile } from "./known";

export const MAKER = "https://jayfruechte.github.io/decentral-ia/maps/";

export type Region = {
  id: string;
  name: string;
  date: string;
  bounds: [number, number, number, number];
  center: [number, number];
  revision: string;
};
export const metro: Region = {
  id: "desmoines",
  name: "Des Moines area",
  date: "2026-12-23",
  center: [-93.626, 41.592],
  bounds: [-93.89, 41.46, -93.38, 41.78],
  revision: "",
};
function layers(id: string): LayerSpecification[] {
  const roadWidth = ["interpolate", ["linear"], ["zoom"], 10, 1, 14, 3, 17, 12];
  const list = [
    ...["park", "water"].map((k, i) => ({
      type: "fill",
      "source-layer": k,
      paint: { "fill-color": i ? "#90c9e5" : "#c3debd" },
    })),
    ...["waterway", "rail", "runway"].map((k, i) => ({
      type: "line",
      "source-layer": k,
      paint: { "line-color": i ? "#aeada6" : "#90c9e5", "line-width": 1.8 },
    })),
    {
      type: "line",
      "source-layer": "road",
      paint: {
        "line-color": "#cfcfc8",
        "line-width": [
          "interpolate",
          ["linear"],
          ["zoom"],
          10,
          1.5,
          14,
          4,
          17,
          14,
        ],
      },
    },
    {
      type: "line",
      "source-layer": "road",
      paint: {
        "line-color": [
          "match",
          ["get", "class"],
          "highway",
          "#e8a868",
          "major",
          "#ffe0a5",
          "#fff",
        ],
        "line-width": roadWidth,
      },
    },
    ...["place", "road"].map((k, i) => ({
      type: "symbol",
      "source-layer": k,
      minzoom: i ? 12 : 8,
      layout: {
        "text-field": ["get", "name"],
        "symbol-placement": i ? "line" : "point",
        "text-font": ["Arial"],
        "text-size": i ? 11 : 15,
      },
      paint: {
        "text-color": "#455761",
        "text-halo-color": "#fff",
        "text-halo-width": 1.4,
      },
    })),
  ];
  return list.map(
    (l, i) => ({ ...l, source: id, id: id + "-" + i }) as LayerSpecification,
  );
}
export function Regions({
  map,
  regions,
  home,
  refresh,
  onPlaces,
  onKnown,
}: {
  map?: Atlas;
  regions: Region[];
  home: string;
  refresh: () => Promise<void>;
  onPlaces: (places: Place[]) => void;
  onKnown: (files: (KnownFile | null)[]) => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [error, warn] = useState("");
  const [busy, hold] = useState(false);
  const [notice, say] = useState("");
  const revision = regions.map((m) => m.revision).join(",");
  const all = [metro, ...regions];
  useEffect(() => {
    if (!map) return;
    const installed: string[] = [];
    function draw() {
      for (const r of regions) {
        const id = "region-" + r.revision;
        map!.addSource(id, {
          type: "vector",
          minzoom: 8,
          maxzoom: 14,
          bounds: r.bounds,
          tiles: [
            location.origin +
              "/api/maps/" +
              r.id +
              "/{z}/{x}/{y}?v=" +
              r.revision,
          ],
        });
        installed.push(id);
        for (const layer of layers(id))
          map!.addLayer(
            layer,
            map!.getLayer("radio-grid")
              ? "radio-grid"
              : map!.getLayer("measure-fill")
                ? "measure-fill"
                : undefined,
          );
      }
    }
    if (map.isStyleLoaded()) draw();
    else map.once("idle", draw);
    let live = true;
    if (regions.length)
      api("maps")
        .then(
          (rows: (Region & { places: Place[]; known: KnownFile | null })[]) => {
            if (!live) return;
            onPlaces(rows.flatMap((r) => r.places));
            onKnown(rows.map((r) => r.known));
          },
        )
        .catch(() => {
          if (live) warn("Could not read map places.");
        });
    else {
      onPlaces([]);
      onKnown([]);
    }
    return () => {
      live = false;
      map.off("idle", draw);
      if (!map.getStyle()) return;
      for (const id of installed) {
        for (const l of layers(id))
          if (map.getLayer(l.id)) map.removeLayer(l.id);
        if (map.getSource(id)) map.removeSource(id);
      }
    };
  }, [map, revision]);
  async function run(fn: () => Promise<string>) {
    hold(true);
    warn("");
    say("");
    try {
      const msg = await fn();
      await refresh();
      say(msg);
    } catch (e) {
      warn(String(e));
    } finally {
      hold(false);
    }
  }
  return (
    <>
      <button
        aria-label="Offline maps"
        aria-haspopup="dialog"
        onClick={() => dialog.current?.showModal()}
      >
        <MapIcon size={16} />
        Maps
      </button>
      <dialog
        ref={dialog}
        className="dialog regionDialog"
        aria-labelledby="region-title"
      >
        <div className="stationHeading">
          <h2 id="region-title">Offline maps</h2>
          <button
            aria-label="Close maps"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        <p>
          Home is used for new street crossings. Crossings found only elsewhere
          go to review. Existing reports keep their pins.
        </p>
        <p>
          <b>Somewhere else?</b> Make a map of anywhere in the world on the{" "}
          <a href={MAKER} target="_blank" rel="noreferrer">
            map maker page
          </a>
          , then add the file below. That page needs the internet. This station
          doesn't.
        </p>
        {all.map((r) => (
          <div key={r.id} className="regionRow">
            <b>{r.name}</b> {home === r.id && <span>Home</span>}
            <p>
              {r.date.slice(0, 10)} · {r === metro ? "Built in" : "Imported"}
            </p>
            <div className="actions">
              <button
                className="outline"
                onClick={() => {
                  dialog.current?.close();
                  map?.easeTo({ center: r.center, zoom: 12.6 });
                }}
              >
                Show on map
              </button>
              {home !== r.id && (
                <button
                  disabled={busy}
                  onClick={() =>
                    run(async () => {
                      await api("maps/" + r.id + "/home", {});
                      return "Home changed.";
                    })
                  }
                >
                  Set home
                </button>
              )}
              {r !== metro && (
                <button
                  disabled={busy}
                  onClick={() => {
                    if (
                      confirm(
                        "Remove " +
                          r.name +
                          " from this workspace? Reports and drawings stay saved.",
                      )
                    )
                      void run(async () => {
                        await api("maps/" + r.id + "/remove", {});
                        return "Map removed.";
                      });
                  }}
                >
                  Remove
                </button>
              )}
            </div>
          </div>
        ))}
        <label>
          Add or replace a .diamap file
          <input
            type="file"
            accept=".diamap"
            disabled={busy}
            onChange={(e) => {
              const file = e.target.files?.[0];
              e.currentTarget.value = "";
              if (!file) return;
              if (
                regions.length &&
                !confirm(
                  "Install this map? A package with the same map ID will replace the existing copy.",
                )
              )
                return;
              void run(async () => {
                if (file.size > 200000000)
                  throw Error("Maximum map size is 200 MB.");
                const res = await fetch("/api/maps", {
                  method: "POST",
                  headers: { "X-Decentral": "1" },
                  body: file,
                });
                const result = await res.json();
                if (!res.ok) throw Error(result.detail);
                map?.easeTo({ center: result.center, zoom: 11.5 });
                return (
                  "Installed " +
                  result.name +
                  (home === result.id
                    ? "."
                    : ". If you live there, choose Set home.")
                );
              });
            }}
          />
        </label>
        <p role="status">{busy ? "Checking map…" : notice}</p>
        {error && <p role="alert">{error}</p>}
        <p>
          © OpenStreetMap contributors · ODbL. Use files from sources you trust.
        </p>
      </dialog>
    </>
  );
}
