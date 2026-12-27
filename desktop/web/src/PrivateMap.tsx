import { areaLabel, closed, geometry } from "./areas";
import { distance, radius } from "./drawing";
import { useEffect, useState } from "react";
import { createPortal } from "react-dom";
import {
  Marker,
  LngLatBounds,
  type Map as AtlasMap,
  type GeoJSONSource,
} from "maplibre-gl";
import {
  LockKeyhole,
  StickyNote,
  Waypoints,
  X,
  Eye,
  EyeOff,
  Trash2,
} from "lucide-react";
import { api, ApiError } from "./model";
import { milesBetween } from "./filters";

export type Point = [number, number];
export type Sketch = {
  id?: number;
  original?: string;
  kind: "note" | "line";
  points: Point[];
  title: string;
};

function lengthLabel(points: Point[]) {
  const r = radius(points);
  if (r) return distance(r) + " radius";
  const miles = points.reduce(
    (s, p, i) => s + (i ? milesBetween(points[i - 1], p) : 0),
    0,
  );
  return miles < 0.1
    ? Math.round(miles * 5280) + " ft"
    : miles.toFixed(2) + " mi";
}

function Note({
  map,
  note,
  open,
}: {
  map: AtlasMap;
  note: Sketch;
  open: () => void;
}) {
  const [el] = useState(() => document.createElement("div"));
  const [lng, lat] = note.points[0];
  useEffect(() => {
    const marker = new Marker({
      element: el,
      anchor: "bottom-left",
      offset: [4, -6],
    })
      .setLngLat([lng, lat])
      .addTo(map);
    return () => {
      marker.remove();
    };
  }, [map, el, lng, lat]);
  return createPortal(
    <button
      className="notePin"
      aria-label={"Open note " + note.title}
      title={note.title}
      onClick={(e) => {
        e.stopPropagation();
        open();
      }}
    >
      <StickyNote size={16} />
    </button>,
    el,
  );
}

export function PrivateMap({
  reports,
  map,
  draft,
  edit,
  adding,
  add,
  measuring,
  measure,
  finish,
  placing,
  temporary,
}: {
  reports: { lon: number | null; lat: number | null }[];
  map: AtlasMap;
  draft?: Sketch;
  edit: (s?: Sketch) => void;
  adding: boolean;
  add: (v: boolean) => void;
  measuring: boolean;
  measure: () => void;
  finish: () => void;
  placing: boolean;
  temporary: boolean;
}) {
  const [items, set] = useState<Sketch[]>([]),
    [panel, show] = useState(false),
    [visible, see] = useState(true),
    [error, warn] = useState(""),
    [conflict, setConflict] = useState(false),
    [busy, wait] = useState(false),
    [query, search] = useState("");
  const refresh = async () => set(await api("sketches"));
  useEffect(() => {
    const load = () => void refresh().catch((e) => warn(String(e)));
    load();
    // A sync with the iPhone can change these while they're on screen.
    window.addEventListener("synced", load);
    return () => window.removeEventListener("synced", load);
  }, []);
  const open = (s: Sketch) => {
    warn("");
    show(true);
    add(false);
    setConflict(false);
    edit({ ...s, original: s.title });
    // Keep the selection in the visible map above or beside the editor.
    const { clientWidth, clientHeight } = map.getContainer();
    const padding =
      clientWidth <= 620
        ? {
            left: 25,
            right: 74,
            top: 125,
            bottom: Math.round(clientHeight * 0.42) + 48,
          }
        : { left: 365, right: 80, top: 70, bottom: 55 };
    if (s.kind === "note")
      map.easeTo({
        center: s.points[0],
        offset: [
          (padding.left - padding.right) / 2,
          (padding.top - padding.bottom) / 2,
        ],
        duration: 350,
      });
    else
      map.fitBounds(
        s.points.reduce((b, p) => b.extend(p), new LngLatBounds()),
        { padding, maxZoom: 16, duration: 400 },
      );
  };
  useEffect(() => {
    const draw = () => {
      const data = {
        type: "FeatureCollection" as const,
        features: items
          .filter((s) => visible && s.kind === "line")
          .map((s) => ({
            type: "Feature" as const,
            properties: { id: s.id },
            geometry: geometry(s.points),
          })),
      };
      const source = map.getSource("saved") as GeoJSONSource | undefined;
      if (source) {
        source.setData(data);
        return;
      }
      map.addSource("saved", { type: "geojson", data });
      map.addLayer({
        id: "saved-fill",
        type: "fill",
        source: "saved",
        filter: ["==", ["geometry-type"], "Polygon"],
        paint: { "fill-color": "#7450bd", "fill-opacity": 0.16 },
      });
      map.addLayer({
        id: "saved-edge",
        source: "saved",
        type: "line",
        paint: { "line-width": 7, "line-color": "#fff", "line-opacity": 0.88 },
      });
      map.addLayer({
        id: "saved-path",
        source: "saved",
        type: "line",
        paint: {
          "line-width": 4,
          "line-color": "#7450bd",
          "line-dasharray": [2, 1],
        },
      });
    };
    if (map.isStyleLoaded() || map.getSource("saved")) draw();
    else map.once("idle", draw);
    return () => {
      map.off("idle", draw);
    };
  }, [items, map, visible]);
  async function commit(remove = false, copy = false) {
    if (!draft || busy) return;
    if (remove && !confirm("Delete this item from your local map?")) return;
    wait(true);
    warn("");
    try {
      if (draft.id && !copy)
        await api("sketches/" + draft.id, {
          action: remove ? "delete" : "rename",
          original: draft.original,
          title: draft.title,
        });
      else
        await api("sketches", {
          kind: draft.kind,
          title: draft.title,
          points: draft.points,
        });
      setConflict(false);
      edit();
      if (!draft.id && draft.kind === "line") finish();
      see(true);
      show(true);
      search("");
      await refresh();
    } catch (e) {
      if (
        draft.id &&
        !copy &&
        e instanceof ApiError &&
        [404, 409].includes(e.status)
      ) {
        setConflict(true);
        warn(
          e.message +
            " Your draft is still here. Save a separate copy or close to discard your changes.",
        );
      } else warn(String(e));
    } finally {
      wait(false);
    }
  }
  const filtered = items.filter((i) =>
    i.title.toLowerCase().includes(query.toLowerCase()),
  );
  return (
    <>
      {visible &&
        !placing &&
        items
          .filter((i) => i.kind === "note")
          .map((i) => (
            <Note
              key={i.id}
              map={map}
              note={i}
              open={() => {
                if (!draft && !adding && !placing) open(i);
              }}
            />
          ))}
      <button
        className="privateToggle"
        aria-label="Private map"
        disabled={placing}
        aria-expanded={!placing && (panel || !!draft)}
        onClick={() => {
          if (!draft) {
            show(!panel);
            add(false);
            warn("");
          }
        }}
      >
        <LockKeyhole size={15} />
        {placing && (adding || draft || measuring) ? (
          "Private work paused"
        ) : (
          <>
            Private map <b>{items.length}</b>
          </>
        )}
      </button>
      {adding && !placing && (
        <div className="measure">
          <b>Click the map to place a private note</b>
          <button
            onClick={() => {
              add(false);
              show(true);
            }}
          >
            Cancel
          </button>
        </div>
      )}
      {(panel || draft) && !adding && !placing && (
        <div className="privatePanel">
          <div className="row">
            <strong>
              {draft
                ? draft.kind === "note"
                  ? "Private note"
                  : closed(draft.points)
                    ? "Private area"
                    : "Saved line"
                : "My map"}
            </strong>
            <button
              disabled={busy}
              aria-label="Close private map"
              onClick={() => {
                if (
                  draft &&
                  draft.title !== (draft.original ?? "") &&
                  !confirm("Discard unsaved private edits?")
                )
                  return;
                if (conflict) {
                  setConflict(false);
                  void refresh().catch((e) => warn(String(e)));
                }
                show(false);
                edit();
                warn("");
              }}
            >
              <X size={17} />
            </button>
          </div>
          <p>
            {temporary
              ? "Drill only · clears on exit"
              : "Only in this workspace"}{" "}
            · Never sent by radio
          </p>
          {error && <p role="alert">{error}</p>}
          {draft ? (
            <form
              onSubmit={(e) => {
                e.preventDefault();
                void commit(false, conflict);
              }}
            >
              <p>
                {draft.kind === "note"
                  ? draft.points[0]
                      .slice()
                      .reverse()
                      .map((v) => v.toFixed(5))
                      .join(", ")
                  : closed(draft.points)
                    ? lengthLabel(draft.points) +
                      (radius(draft.points) ? " · " : " around · ") +
                      areaLabel(draft.points, reports)
                    : lengthLabel(draft.points) +
                      " · " +
                      draft.points.length +
                      " points"}
              </p>
              <textarea
                autoFocus
                required
                maxLength={draft.kind === "note" ? 500 : 100}
                placeholder={
                  draft.kind === "note"
                    ? "Private note text"
                    : closed(draft.points)
                      ? "Area name"
                      : "Line name"
                }
                disabled={busy}
                aria-label={
                  draft.kind === "note"
                    ? "Private note text"
                    : closed(draft.points)
                      ? "Area name"
                      : "Line name"
                }
                value={draft.title}
                onChange={(e) => edit({ ...draft, title: e.target.value })}
              />
              <div className="row">
                {draft.id && !conflict && (
                  <button
                    type="button"
                    disabled={busy}
                    className="outline"
                    onClick={() => commit(true)}
                  >
                    <Trash2 size={15} />
                    Delete
                  </button>
                )}
                <button
                  className="primary"
                  disabled={!draft.title.trim() || busy}
                >
                  {conflict
                    ? "Save as copy"
                    : "Save " + (closed(draft.points) ? "area" : draft.kind)}
                </button>
              </div>
            </form>
          ) : (
            <>
              <div className="actions">
                <button
                  className="primary"
                  disabled={measuring}
                  onClick={() => {
                    finish();
                    add(true);
                    show(false);
                  }}
                >
                  <StickyNote size={15} />
                  Add note
                </button>
                <button
                  className="outline"
                  disabled={measuring}
                  onClick={() => {
                    measure();
                    show(false);
                  }}
                >
                  <Waypoints size={15} />
                  Draw
                </button>
              </div>
              {measuring && (
                <p>
                  Save or finish your measurement before starting another
                  drawing.
                </p>
              )}
              <div className="row">
                <input
                  aria-label="Find on my map"
                  placeholder="Find on my map"
                  value={query}
                  onChange={(e) => search(e.target.value)}
                />
                <button
                  aria-label={
                    visible ? "Hide private items" : "Show private items"
                  }
                  onClick={() => see(!visible)}
                >
                  {visible ? <Eye size={17} /> : <EyeOff size={17} />}
                </button>
              </div>
              {filtered.map((i) => (
                <button
                  key={i.id}
                  className="savedItem"
                  onClick={() => {
                    see(true);
                    open(i);
                  }}
                >
                  {i.kind === "note" ? (
                    <StickyNote size={17} />
                  ) : (
                    <Waypoints size={17} />
                  )}
                  <span>{i.title}</span>
                  {i.kind === "line" && (
                    <small>
                      {areaLabel(i.points) || lengthLabel(i.points)}
                    </small>
                  )}
                </button>
              ))}
              {!filtered.length && (
                <p>
                  {items.length
                    ? "No matches"
                    : "Save a note, or draw a line, area or circle."}
                </p>
              )}
            </>
          )}
        </div>
      )}
    </>
  );
}
