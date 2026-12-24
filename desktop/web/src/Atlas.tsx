import workerUrl from "maplibre-gl/dist/maplibre-gl-worker.mjs?url";
import { setWorkerUrl } from "maplibre-gl";
setWorkerUrl(workerUrl);
import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Map as AtlasMap, Marker, type StyleSpecification } from "maplibre-gl";
import "maplibre-gl/dist/maplibre-gl.css";
import { Plus, Minus, LocateFixed, MapPinned, Layers } from "lucide-react";
import { type Entry, types, category } from "./model";

const center: [number, number] = [-93.626, 41.592];
const filter = (k: string) => ["==", ["get", "k"], k];
const width = (size: number) => [
  "interpolate",
  ["linear"],
  ["zoom"],
  9,
  size * 0.12,
  13,
  size,
  16,
  size * 4,
];
const style = {
  version: 8,
  sources: {
    metro: { type: "geojson", data: location.origin + "/api/map", maxzoom: 15 },
  },
  layers: [
    {
      id: "land",
      type: "background",
      paint: { "background-color": "#e8e9e4" },
    },
    ...["park", "water"].map((k, i) => ({
      id: k,
      source: "metro",
      type: "fill",
      filter: filter(k),
      paint: { "fill-color": i ? "#90c9e5" : "#c3debd" },
    })),
    ...[1, 2].map((r) => ({
      id: "river" + r,
      type: "line",
      source: "metro",
      filter: ["all", filter("river"), ["==", ["get", "r"], r]],
      paint: { "line-width": width(r == 2 ? 29 : 2), "line-color": "#90c9e5" },
    })),
    ...[1, 2, 3, 4].flatMap((r) =>
      [0, 1].map((inner) => ({
        id: "road" + r + inner,
        type: "line",
        source: "metro",
        minzoom: r == 1 ? 11 : 8,
        filter: ["all", filter("road"), ["==", ["get", "r"], r]],
        layout: { "line-cap": "round", "line-join": "round" },
        paint: {
          "line-color": inner
            ? r === 4
              ? "#ffe0a5"
              : "#ffffff"
            : r === 4
              ? "#debc80"
              : "#d7dad4",
          "line-width": width([0, 3, 5, 7, 8][r] + (inner ? 0 : 1.7)),
        },
      })),
    ),
    ...[4, 3, 2, 1].map((r) => ({
      id: "name" + r,
      type: "symbol",
      source: "metro",
      minzoom: r === 1 ? 13.5 : 11,
      filter: ["all", filter("road"), ["==", ["get", "r"], r]],
      layout: {
        "symbol-placement": "line",
        "text-field": ["get", "n"],
        "text-font": ["Arial"],
        "text-size": r > 2 ? 12 : 11,
        "symbol-spacing": 350,
      },
      paint: {
        "text-color": "#626d70",
        "text-halo-color": "#ffffff",
        "text-halo-width": 1.4,
      },
    })),
  ],
} as StyleSpecification;

function Pin({
  map,
  r,
  pick,
  active,
}: {
  map: AtlasMap;
  r: Entry;
  pick: () => void;
  active: boolean;
}) {
  const [el] = useState(() => document.createElement("div"));
  useEffect(() => {
    const pin = new Marker({ element: el, anchor: "bottom" })
      .setLngLat([r.lon!, r.lat!])
      .addTo(map);
    return () => {
      pin.remove();
    };
  }, [map, el, r.lon, r.lat]);
  const { icon: Icon, color, label } = category(r.kind);
  return createPortal(
    <button
      aria-label={label + " marker"}
      className={"pin " + (active ? "active" : "")}
      style={{ background: color }}
      onClick={(e) => {
        e.stopPropagation();
        pick();
      }}
    >
      <Icon size={18} />
    </button>,
    el,
  );
}
export function Atlas({
  rows,
  selected,
  pick,
  onPoint,
  placing,
}: {
  rows: Entry[];
  selected?: Entry;
  pick: (e: Entry) => void;
  onPoint: (lon: number, lat: number) => void;
  placing: boolean;
}) {
  const ref = useRef<HTMLDivElement>(null),
    click = useRef(onPoint);
  click.current = onPoint;
  const [map, set] = useState<AtlasMap>(),
    [error, fail] = useState(""),
    [legend, toggle] = useState(false);
  useEffect(() => {
    try {
      const m = new AtlasMap({
        container: ref.current!,
        style,
        center,
        zoom: 12.55,
        minZoom: 10,
        maxZoom: 17,
        attributionControl: false,
        dragRotate: false,
      });
      m.once("idle", () => {
        m.getCanvas().dataset.ready = "true";
      });
      m.on("click", (e) => click.current(e.lngLat.lng, e.lngLat.lat));
      m.on("error", (e) => {
        console.error(e.error);
        fail("Map rendering error");
      });
      set(m);
      return () => {
        m.remove();
      };
    } catch (e) {
      console.error(e);
      fail("Map unavailable · WebGL 2 required");
    }
  }, []);
  useEffect(() => {
    if (selected?.lon != null)
      map?.easeTo({ center: [selected.lon, selected.lat!], duration: 400 });
  }, [map, selected?.id, selected?.lon]);
  return (
    <main className={placing ? "placing" : ""}>
      <div className="atlas" ref={ref} />
      {map &&
        rows
          .filter((r) => r.lon != null)
          .map((r) => (
            <Pin
              key={r.id}
              map={map}
              r={r}
              active={r.id === selected?.id}
              pick={() => pick(r)}
            />
          ))}
      <div className="place">
        <MapPinned size={17} />
        Des Moines, IA <span>Offline map</span>
      </div>
      {error && <div className="warning maperror">{error}</div>}
      <div className="tools">
        <button aria-label="Zoom in" onClick={() => map?.zoomIn()}>
          <Plus />
        </button>
        <button aria-label="Zoom out" onClick={() => map?.zoomOut()}>
          <Minus />
        </button>
        <button
          aria-label="Reset map"
          onClick={() => map?.easeTo({ center, zoom: 12.55 })}
        >
          <LocateFixed />
        </button>
        <button aria-label="Map legend" onClick={() => toggle(!legend)}>
          <Layers />
        </button>
      </div>
      {legend && (
        <div className="legend">
          {Object.values(types).map(({ icon: I, color, label }) => (
            <div key={label}>
              <I size={16} color={color} />
              {label}
            </div>
          ))}
        </div>
      )}
      <div className="credit">
        © OpenStreetMap contributors · ODbL · openstreetmap.org/copyright
      </div>
    </main>
  );
}
