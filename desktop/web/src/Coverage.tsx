import { useEffect, useRef, useState } from "react";
import { RadioTower, X } from "lucide-react";
import type { GeoJSONSource, Map as Atlas } from "maplibre-gl";
import { api } from "./model";

export type CoverageStatus = {
  count: number;
  mode: "gps" | "fixed" | "off";
  revision: number;
  problem: string;
  available: boolean;
};
type Cell = {
  row: number;
  col: number;
  signal: number | null;
  direct: number;
  relayed: number;
  day: string;
};
const key = {
  Strong: "#007a58",
  Fair: "#c57600",
  Weak: "#bc3b46",
  "Relayed only": "#6554ba",
};
function strength(c: Cell) {
  return c.signal === null
    ? "Relayed only"
    : c.signal >= -7
      ? "Strong"
      : c.signal >= -15
        ? "Fair"
        : "Weak";
}
function bounds(c: Cell): [number, number, number, number] {
  return [
    c.col * 0.0034,
    c.row * 0.0025,
    (c.col + 1) * 0.0034,
    (c.row + 1) * 0.0025,
  ];
}
function geometry(c: Cell) {
  const [w, s, e, n] = bounds(c);
  return {
    type: "Feature" as const,
    properties: { color: key[strength(c)] },
    geometry: {
      type: "Polygon" as const,
      coordinates: [
        [
          [w, s],
          [e, s],
          [e, n],
          [w, n],
          [w, s],
        ],
      ],
    },
  };
}

export function Coverage({
  map,
  status,
  refresh,
  demo,
  connection,
}: {
  map?: Atlas;
  status: CoverageStatus;
  refresh: () => Promise<void>;
  demo: boolean;
  connection: string;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [cells, setCells] = useState<Cell[]>([]);
  const [show, toggle] = useState(false);
  const [open, active] = useState(false);
  const [error, warn] = useState("");
  const [busy, hold] = useState(false);
  const [center, choose] = useState<[number, number]>([0, 0]);
  const recording = status.mode !== "off";
  useEffect(() => {
    let live = true;
    if (!status.count) {
      setCells([]);
      toggle(false);
    } else if (open || show)
      api("coverage")
        .then((v) => {
          if (live) setCells(v);
        })
        .catch(() => {
          if (live) warn("Cannot read coverage.");
        });
    return () => {
      live = false;
    };
  }, [show, open, status.count, status.revision]);
  useEffect(() => {
    if (!map) return;
    const data = {
      type: "FeatureCollection" as const,
      features: show ? cells.map(geometry) : [],
    };
    function draw() {
      const source = map!.getSource("reception") as GeoJSONSource | undefined;
      if (source) {
        source.setData(data);
        return;
      }
      if (!show) return;
      map!.addSource("reception", { type: "geojson", data });
      map!.addLayer(
        {
          id: "radio-grid",
          type: "fill",
          source: "reception",
          paint: {
            "fill-color": ["get", "color"],
            "fill-opacity": 0.44,
            "fill-outline-color": "#fff",
          },
        },
        map!.getLayer("measure-fill") ? "measure-fill" : undefined,
      );
    }
    if (map.getSource("reception") || map.isStyleLoaded()) draw();
    else map.once("idle", draw);
    return () => {
      map.off("idle", draw);
    };
  }, [map, cells, show]);
  async function configure(mode: string) {
    if (
      mode === "clear" &&
      !confirm(
        "Delete all local coverage squares and stop recording? This cannot be undone.",
      )
    )
      return;
    hold(true);
    warn("");
    try {
      await api(
        "coverage",
        mode === "fixed" ? { mode, lon: center[0], lat: center[1] } : { mode },
      );
      if (mode === "clear") {
        toggle(false);
        setCells([]);
      }
      await refresh();
    } catch (e) {
      warn(String(e));
    } finally {
      hold(false);
    }
  }
  function focus(list: Cell[]) {
    if (!list.length || !map) return;
    const box = list
      .map(bounds)
      .reduce(([a, b, c, d], [w, s, e, n]) => [
        Math.min(a, w),
        Math.min(b, s),
        Math.max(c, e),
        Math.max(d, n),
      ]);
    toggle(true);
    dialog.current?.close();
    map.fitBounds(box, { padding: 80, maxZoom: 14, duration: 450 });
  }
  return (
    <>
      <button
        className="coverageButton"
        aria-haspopup="dialog"
        aria-label="Radio coverage"
        onClick={() => {
          if (!map) return;
          const p = map.getCenter().wrap();
          choose([p.lng, p.lat]);
          active(true);
          dialog.current?.showModal();
        }}
      >
        <RadioTower size={16} />
        Coverage{recording && <b>On</b>}
      </button>
      <dialog
        ref={dialog}
        className="dialog reception"
        aria-labelledby="coverageTitle"
        onClose={() => active(false)}
      >
        <div className="stationHeading">
          <h2 id="coverageTitle">Radio coverage</h2>
          <button
            aria-label="Close coverage"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        <b>
          {demo
            ? "Simulated reception"
            : recording
              ? status.mode === "gps"
                ? "Using radio GPS"
                : "Using a fixed receiver"
              : "Recording off"}
        </b>
        {status.available ? (
          <>
            <p>
              Use a fresh position from the attached radio, or center the map
              where your stationary receiver sits before opening this panel.
              Stop fixed recording before moving.
            </p>
            {recording ? (
              <>
                <p role="status">
                  {connection} ·{" "}
                  {status.problem || "Listening for local radio packets"}
                </p>
                <button
                  className="outline wide"
                  disabled={busy}
                  onClick={() => configure("off")}
                >
                  Stop recording
                </button>
              </>
            ) : (
              <>
                <button
                  className="outline wide"
                  disabled={busy}
                  onClick={() => configure("gps")}
                >
                  Record using radio GPS
                </button>
                <button
                  className="outline wide"
                  disabled={busy}
                  onClick={() => configure("fixed")}
                >
                  Record at map center · {center[1].toFixed(4)},{" "}
                  {center[0].toFixed(4)}
                </button>
              </>
            )}
          </>
        ) : (
          <p>
            Recording requires an attached USB or Bluetooth radio. Wi-Fi and
            test meshes do not record.
          </p>
        )}
        <p>
          Recording stops when the station exits. The workspace keeps roughly
          900-foot squares, signal summaries and the last day heard. These can
          reveal where you have been.
        </p>
        <label>
          <input
            type="checkbox"
            checked={show}
            disabled={!status.count}
            onChange={(e) => toggle(e.target.checked)}
          />{" "}
          Show coverage · {status.count} squares
        </label>
        <div className="signalKey">
          {Object.entries(key).map(([name, color]) => (
            <div key={name}>
              <i style={{ background: color }} />
              {name}
            </div>
          ))}
        </div>
        <p>
          Blank areas have no samples. Reception does not tell you whether
          others can hear you. Signal averages use direct packets only.
        </p>
        {error && <p role="alert">{error}</p>}
        {!!cells.length && (
          <>
            <div className="actions">
              <button className="primary" onClick={() => focus(cells)}>
                See coverage
              </button>
              <button disabled={busy} onClick={() => configure("clear")}>
                Delete coverage
              </button>
            </div>
            <div className="cellList">
              {cells.slice(0, 25).map((c) => (
                <button key={c.row + "," + c.col} onClick={() => focus([c])}>
                  <i style={{ background: key[strength(c)] }} />
                  <div>
                    {strength(c)}{" "}
                    {c.signal !== null && c.signal.toFixed(1) + " dB"} · {c.day}
                    <br />
                    {c.direct} direct · {c.relayed} relayed
                  </div>
                </button>
              ))}
            </div>
          </>
        )}
      </dialog>
      {show && (
        <div className="signalKey mapKey">
          {Object.entries(key).map(([name, color]) => (
            <div key={name}>
              <i style={{ background: color }} />
              {name}
            </div>
          ))}
          <button aria-label="Hide coverage" onClick={() => toggle(false)}>
            <X size={16} />
          </button>
        </div>
      )}
    </>
  );
}
