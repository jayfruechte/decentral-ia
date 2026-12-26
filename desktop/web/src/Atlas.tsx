import { Coverage, type CoverageStatus } from "./Coverage";
import { Weather, type WeatherStatus } from "./Weather";
import { Regions, metro, type Region } from "./Regions";
import type { Place } from "./Places";
import { Places } from "./Places";
import { areaLabel, closed, geometry } from "./areas";
import { PrivateMap, type Sketch } from "./PrivateMap";
import workerUrl from "maplibre-gl/dist/maplibre-gl-worker.mjs?url";
import { setWorkerUrl } from "maplibre-gl";
setWorkerUrl(workerUrl);
import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Map as AtlasMap, Marker, type StyleSpecification } from "maplibre-gl";
import "maplibre-gl/dist/maplibre-gl.css";
import {
  Crosshair,
  History,
  Plus,
  Minus,
  LocateFixed,
  Layers,
  Ruler,
} from "lucide-react";
import type { GeoJSONSource } from "maplibre-gl";
import { milesBetween } from "./filters";
import { type Entry, types, category } from "./model";

const center: [number, number] = [-93.626, 41.592];
// Leave room for map controls above the northwest demo pins.
function homeZoom(container: HTMLElement) {
  return container.clientWidth < 720 || container.clientHeight < 650
    ? 12.05
    : 12.55;
}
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
  count,
}: {
  map: AtlasMap;
  r: Entry;
  pick: () => void;
  active: boolean;
  count: number;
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
      {count > 1 && <small>{count}</small>}
      {r.status === "Verified" && <i title="Verified by you">✓</i>}
    </button>,
    el,
  );
}
export function Atlas({
  coverage,
  weather,
  demo,
  connection,
  regions,
  home,
  refresh,
  reviewing,
  past,
  lookBack,
  rows,
  selected,
  pick,
  onPoint,
  placing,
  center: moved,
  temporary,
}: {
  coverage?: CoverageStatus;
  weather?: WeatherStatus;
  demo: boolean;
  connection: string;
  regions: Region[];
  home: string;
  refresh: () => Promise<void>;
  reviewing: boolean;
  past: boolean;
  lookBack: () => void;
  rows: Entry[];
  temporary: boolean;
  selected?: Entry;
  pick: (e: Entry) => void;
  onPoint: (lon: number, lat: number) => void;
  placing: boolean;
  center: { current: [number, number] };
}) {
  const [extras, setExtras] = useState<Place[]>([]);
  const homeCenter = regions.find((r) => r.id === home)?.center ?? metro.center;
  const ref = useRef<HTMLDivElement>(null),
    click = useRef(onPoint);
  click.current = onPoint;
  const [map, set] = useState<AtlasMap>(),
    [error, fail] = useState(""),
    [legend, toggle] = useState(false),
    // The path being measured; undefined when not measuring. It isn't saved or sent.
    [measurement, trace] = useState<[number, number][]>();
  const initialHome = useRef(false);
  useEffect(() => {
    if (!map || initialHome.current || !home) return;
    initialHome.current = true;
    if (home !== metro.id && !selected) map.jumpTo({ center: homeCenter });
  }, [map, home]);
  // Report placement temporarily owns map clicks. Keep private work in memory.
  const path = placing ? undefined : measurement;
  const stopMeasuring = () => {
    if (!path?.length || confirm("Discard this measurement?")) trace(undefined);
  };
  const [draft, edit] = useState<Sketch>(),
    [adding, add] = useState(false);
  const mode = useRef({ adding, draft, placing });
  mode.current = { adding, draft, placing };
  const tracing = useRef(false);
  tracing.current = !!path;
  useEffect(() => {
    try {
      const m = new AtlasMap({
        container: ref.current!,
        style,
        center,
        zoom: homeZoom(ref.current!),
        minZoom: 10,
        maxZoom: 17,
        attributionControl: false,
        dragRotate: false,
      });
      m.once("idle", () => {
        m.getCanvas().dataset.ready = "true";
      });
      const choose = (lng: number, lat: number) => {
        if (mode.current.placing) return click.current(lng, lat);
        if (mode.current.draft) return;
        if (mode.current.adding) {
          add(false);
          edit({
            kind: "note",
            title: "",
            points: [[lng, lat]],
          });
          return;
        }
        if (tracing.current)
          trace((p) =>
            !p || closed(p) || p.length >= 500 ? p : [...p, [lng, lat]],
          );
        else click.current(lng, lat);
      };
      m.on("click", ({ lngLat }) => choose(lngLat.wrap().lng, lngLat.lat));
      const canvas = m.getCanvas();
      const placeCenter = (event: KeyboardEvent) => {
        const { adding, draft, placing } = mode.current;
        if (
          event.key !== "Enter" ||
          event.repeat ||
          event.isComposing ||
          (!placing && (draft || (!adding && !tracing.current)))
        )
          return;
        event.preventDefault();
        m.stop();
        const point = m.getCenter().wrap();
        choose(point.lng, point.lat);
      };
      canvas.addEventListener("keydown", placeCenter);
      m.on("moveend", () => {
        const at = m.getCenter();
        moved.current = [at.lng, at.lat];
      });
      m.on("error", (e) => {
        console.error(e.error);
        fail("Map rendering error");
      });
      set(m);
      return () => {
        canvas.removeEventListener("keydown", placeCenter);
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
  useEffect(() => {
    if (!map) return;
    const data = {
      type: "FeatureCollection" as const,
      features: [
        ...(path && path.length > 1
          ? [
              {
                type: "Feature" as const,
                properties: {},
                geometry: geometry(path),
              },
            ]
          : []),
        ...(path ?? []).map((p) => ({
          type: "Feature" as const,
          properties: {},
          geometry: { type: "Point" as const, coordinates: p },
        })),
      ],
    };
    const show = () => {
      const source = map.getSource("measure") as GeoJSONSource | undefined;
      if (source) return source.setData(data);
      map.addSource("measure", { type: "geojson", data });
      map.addLayer({
        id: "measure-fill",
        type: "fill",
        source: "measure",
        filter: ["==", ["geometry-type"], "Polygon"],
        paint: { "fill-color": "#7450bd", "fill-opacity": 0.16 },
      });
      map.addLayer({
        id: "measure-line",
        type: "line",
        source: "measure",
        paint: { "line-width": 4, "line-color": "#111111" },
      });
      map.addLayer({
        id: "measure-dot",
        type: "circle",
        source: "measure",
        filter: ["==", ["geometry-type"], "Point"],
        paint: { "circle-radius": 5, "circle-color": "#111111" },
      });
    };
    if (map.isStyleLoaded() || map.getSource("measure")) show();
    else map.once("idle", show);
    return () => {
      map.off("idle", show);
    };
  }, [map, path]);
  const picking =
    placing ||
    (!draft && (adding || (!!path && !closed(path) && path.length < 500)));
  const [position, reportPosition] = useState("");
  const [focused, focus] = useState(false);
  useEffect(() => {
    if (!map || !picking) return;
    const canvas = map.getCanvas();
    const describe = () => {
      const point = map.getCenter().wrap();
      reportPosition(point.lat.toFixed(5) + ", " + point.lng.toFixed(5));
    };
    const show = () => {
      focus(true);
      describe();
    };
    const hide = () => focus(false);
    canvas.setAttribute("aria-describedby", "map-keyboard");
    canvas.addEventListener("focus", show);
    canvas.addEventListener("blur", hide);
    map.on("moveend", describe);
    if (document.activeElement === canvas) show();
    return () => {
      canvas.removeAttribute("aria-describedby");
      canvas.removeEventListener("focus", show);
      canvas.removeEventListener("blur", hide);
      map.off("moveend", describe);
      hide();
    };
  }, [map, picking]);
  const measuring = !!path;
  useEffect(() => {
    if (reviewing || (!placing && (adding || measuring)))
      map?.getCanvas().focus({ preventScroll: true });
  }, [map, reviewing, adding, measuring, placing]);
  const miles = (path ?? []).reduce(
    (total, p, i) => (i ? total + milesBetween(path![i - 1], p) : 0),
    0,
  );
  // Pins under one click are offered as a list: distress first, then newest.
  const [pile, stack] = useState<number[]>([]);
  const placed = rows.filter((r) => r.lon != null);
  const open = (r: Entry) => {
    if (placing) return click.current(r.lon!, r.lat!);
    if (draft) return;
    if (adding) {
      add(false);
      edit({ kind: "note", title: "", points: [[r.lon!, r.lat!]] });
      return;
    }
    if (path && !closed(path))
      return path.length < 500 && trace([...path, [r.lon!, r.lat!]]);
    const at = map!.project([r.lon!, r.lat!]);
    const near = placed.filter((o) => {
      const p = map!.project([o.lon!, o.lat!]);
      return Math.hypot(p.x - at.x, p.y - at.y) < 24;
    });
    if (near.length < 2) return pick(r);
    near.sort(
      (a, b) =>
        Number(b.kind === "SOS") - Number(a.kind === "SOS") ||
        b.created - a.created,
    );
    stack(near.map((o) => o.id));
  };
  const listed = pile.flatMap((id) => placed.filter((r) => r.id === id));
  const same = (r: Entry) =>
    placed.filter((o) => o.lon === r.lon && o.lat === r.lat).length;
  return (
    <main className={placing || adding || path ? "placing" : ""}>
      <div className="atlas" ref={ref} />
      {picking && (
        <>
          <div className="mapKeyboard" id="map-keyboard" hidden={!focused}>
            Arrows move · Enter{" "}
            {reviewing
              ? "saves location"
              : placing
                ? "sets pin"
                : adding
                  ? "places note"
                  : "adds point"}
            <div aria-live="polite">{position}</div>
          </div>
          {focused && (
            <Crosshair aria-hidden="true" className="mapCross" size={32} />
          )}
        </>
      )}
      {map &&
        // Distress pins are added last so they sit on top of a pile.
        [...placed]
          .sort((a, b) => Number(a.kind === "SOS") - Number(b.kind === "SOS"))
          .map((r) => (
            <Pin
              key={r.id}
              map={map}
              r={r}
              active={r.id === selected?.id}
              count={same(r)}
              pick={() => open(r)}
            />
          ))}
      {listed.length > 1 && (
        <div className="pile">
          <b>{listed.length} reports here</b>
          <button aria-label="Close list" onClick={() => stack([])}>
            ✕
          </button>
          {listed.map((r) => (
            <button
              key={r.id}
              onClick={() => {
                stack([]);
                pick(r);
              }}
            >
              {category(r.kind).label} · {r.detail || r.location || r.body}
            </button>
          ))}
        </div>
      )}
      <div className="place">
        <Regions
          map={map}
          regions={regions}
          home={home}
          refresh={refresh}
          onPlaces={setExtras}
        />
        <Places extra={extras} map={map} paused={placing || adding || !!path} />
        {weather && <Weather map={map} status={weather} refresh={refresh} />}
        {coverage && (
          <Coverage
            map={map}
            status={coverage}
            refresh={refresh}
            demo={demo}
            connection={connection}
          />
        )}
      </div>
      {map && (
        <PrivateMap
          map={map}
          reports={placed}
          draft={draft}
          edit={edit}
          adding={adding}
          add={add}
          measuring={!!measurement?.length}
          measure={() => trace([])}
          finish={() => trace(undefined)}
          placing={placing}
          temporary={temporary}
        />
      )}
      {error && <div className="warning maperror">{error}</div>}
      <div className="tools">
        <button
          aria-label={past ? "Stop looking back" : "Look back"}
          title="Look back"
          disabled={placing}
          onClick={lookBack}
          aria-pressed={past}
        >
          <History />
        </button>
        <button aria-label="Zoom in" onClick={() => map?.zoomIn()}>
          <Plus />
        </button>
        <button aria-label="Zoom out" onClick={() => map?.zoomOut()}>
          <Minus />
        </button>
        <button
          aria-label="Reset map"
          onClick={() =>
            map?.easeTo({
              center: homeCenter,
              zoom: homeZoom(map.getContainer()),
            })
          }
        >
          <LocateFixed />
        </button>
        <button
          aria-label={path ? "Stop measuring" : "Measure"}
          disabled={!!draft || adding || placing}
          aria-pressed={!!path}
          onClick={path ? stopMeasuring : () => trace([])}
        >
          <Ruler />
        </button>
        <button
          aria-label="Map legend"
          aria-expanded={legend}
          onBlur={() => toggle(false)}
          onClick={(e) => {
            e.currentTarget.focus();
            toggle(!legend);
          }}
          onKeyDown={(e) => {
            if (e.key === "Escape") toggle(false);
          }}
        >
          <Layers />
        </button>
      </div>
      {path && !draft && (
        <div className="measure">
          <b>
            {path.length < 2
              ? "Click the map to measure"
              : miles < 0.1
                ? `${Math.round(miles * 5280)} ft`
                : `${miles.toFixed(2)} mi`}
          </b>
          {closed(path) && <span>{areaLabel(path, placed)}</span>}
          {path.length === 500 && !closed(path) && (
            <span>500 points · undo to close</span>
          )}
          <button
            disabled={!path.length}
            onClick={() => trace(path.slice(0, -1))}
          >
            Undo
          </button>
          {path.length >= 3 && path.length < 500 && !closed(path) && (
            <button onClick={() => trace([...path, path[0]])}>
              Close shape
            </button>
          )}
          {path.length >= 2 && (
            <button
              className="primary"
              onClick={() => edit({ kind: "line", title: "", points: path })}
            >
              {closed(path) ? "Save area" : "Save line"}
            </button>
          )}
          <button onClick={stopMeasuring}>Done</button>
        </div>
      )}
      {legend && (
        <div className="legend">
          {Object.entries(types).map(([k, { icon: I, color, label }]) => (
            <div key={k}>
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
