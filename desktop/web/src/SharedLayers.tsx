import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  LngLatBounds,
  Marker,
  type GeoJSONSource,
  type Map as AtlasMap,
} from "maplibre-gl";
import { Eye, EyeOff, Layers2, StickyNote, Trash2, X } from "lucide-react";
import { geometry } from "./areas";
import { api } from "./model";
import {
  contents,
  kind,
  maker,
  place,
  verdict,
  type Item,
  type Layer,
  type Opened,
} from "./layers";

type Made = { layer: string; name: string; marks: string[]; made: number };
type Mine = {
  layers: Made[];
  marks: (Item & { uid: string })[];
  unlocked: boolean;
  identity: boolean;
};
const day = (n: number) =>
  new Date(n * 1000).toLocaleString(undefined, {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  });

function SharedNote({
  map,
  item,
  open,
}: {
  map: AtlasMap;
  item: Item;
  open: () => void;
}) {
  const [el] = useState(() => document.createElement("div"));
  const [lng, lat] = place(item.points[0]);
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
      className="notePin shared"
      aria-label={"Shared note " + item.title}
      title={item.title}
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

/** Drawings handed over as files: ones from other people, and ones the owner chose to share. */
export function SharedLayers({
  map,
  paused,
}: {
  map: AtlasMap;
  paused: boolean;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [layers, setLayers] = useState<Layer[]>([]);
  const [mine, setMine] = useState<Mine>();
  const [viewed, view] = useState<string>();
  const [opened, preview] = useState<{ file: File; found: Opened }>();
  const [making, make] = useState<{
    layer: string;
    name: string;
    marks: string[];
  }>();
  const [saved, setSaved] = useState("");
  const [busy, hold] = useState(false);
  const [error, warn] = useState("");
  const id = (l: Layer) => l.pk + l.layer;
  const detail = layers.find((l) => id(l) === viewed);

  async function refresh() {
    setLayers(await api("layers"));
    setMine(await api("layers/mine"));
  }
  useEffect(() => {
    void refresh().catch(() => {});
  }, []);
  async function run(work: () => Promise<void>) {
    hold(true);
    warn("");
    try {
      await work();
    } catch (e) {
      warn(e instanceof Error ? e.message : String(e));
    } finally {
      hold(false);
    }
  }
  function back() {
    view(undefined);
    preview(undefined);
    make(undefined);
    setSaved("");
    warn("");
  }
  function open(l?: Layer) {
    back();
    if (l) view(id(l));
    dialog.current?.showModal();
    void run(refresh);
  }
  async function read(file: File, how = "") {
    if (file.size > 2000000) throw Error("Layer files are limited to 2 MB.");
    const res = await fetch("/api/layers/file" + how, {
      method: "POST",
      headers: { "X-Decentral": "1" },
      body: file,
    });
    const found = await res.json();
    if (!res.ok) throw Error(found.detail);
    if (!found.saved) return preview({ file, found });
    await refresh();
    back();
    view(id(found));
  }
  const change = (l: Layer, action: string) =>
    run(async () => {
      await api("layers", { pk: l.pk, layer: l.layer, action });
      if (action === "remove") back();
      await refresh();
    });
  function show(items: Item[]) {
    dialog.current?.close();
    map.fitBounds(
      items
        .flatMap((i) => i.points)
        .reduce((b, p) => b.extend(place(p)), new LngLatBounds()),
      {
        // Clear of the buttons over the map.
        padding: { top: 170, right: 90, bottom: 60, left: 60 },
        maxZoom: 15.5,
        duration: 400,
      },
    );
  }
  const save = () =>
    run(async () => {
      if (!making) return;
      const { file, layer } = await api("layers/mine", making);
      const a = document.createElement("a");
      a.href = URL.createObjectURL(
        new Blob([file], { type: "application/octet-stream" }),
      );
      a.download =
        (making.name.replace(/[^\p{L}\p{N} _-]/gu, "").trim() || "Layer") +
        ".dialayer";
      a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 30000);
      make({ ...making, layer });
      setSaved(a.download);
      await refresh();
    });

  const visible = layers.filter((l) => !l.hidden);
  useEffect(() => {
    const data = {
      type: "FeatureCollection" as const,
      features: visible
        .flatMap((l) => l.items)
        .filter((i) => i.kind === "line")
        .map((i) => ({
          type: "Feature" as const,
          properties: {},
          geometry: geometry(i.points.map(place)),
        })),
    };
    const draw = () => {
      const source = map.getSource("shared") as GeoJSONSource | undefined;
      if (source) return source.setData(data);
      if (!data.features.length) return;
      map.addSource("shared", { type: "geojson", data });
      const below = map.getLayer("saved-fill") ? "saved-fill" : undefined;
      map.addLayer(
        {
          id: "shared-fill",
          type: "fill",
          source: "shared",
          filter: ["==", ["geometry-type"], "Polygon"],
          paint: { "fill-color": "#b8450f", "fill-opacity": 0.14 },
        },
        below,
      );
      map.addLayer(
        {
          id: "shared-edge",
          type: "line",
          source: "shared",
          paint: {
            "line-width": 7,
            "line-color": "#fff",
            "line-opacity": 0.88,
          },
        },
        below,
      );
      map.addLayer(
        {
          id: "shared-path",
          type: "line",
          source: "shared",
          paint: { "line-width": 3.5, "line-color": "#b8450f" },
        },
        below,
      );
    };
    if (map.getSource("shared") || map.isStyleLoaded()) draw();
    else map.once("idle", draw);
    return () => {
      map.off("idle", draw);
    };
  }, [map, layers]);

  const listItems = (items: Item[], tap = false) => (
    <div className="placeResults">
      {items.map((i, n) => {
        const inside = (
          <span>
            {i.title}
            <small>{kind(i)}</small>
          </span>
        );
        return tap ? (
          <button key={n} onClick={() => show([i])}>
            {inside}
          </button>
        ) : (
          <div className="layerItem" key={n}>
            {inside}
          </div>
        );
      })}
    </div>
  );
  const title = opened
    ? opened.found.name
    : detail
      ? detail.name
      : making
        ? making.layer
          ? "Update " + (making.name || "layer")
          : "Share a layer"
        : "Shared layers";
  const chosen = mine?.marks.filter((m) => making?.marks.includes(m.uid)) ?? [];
  return (
    <>
      {!paused &&
        visible.map((l) =>
          l.items.map(
            (i, n) =>
              i.kind === "note" && (
                <SharedNote
                  key={id(l) + n}
                  map={map}
                  item={i}
                  open={() => open(l)}
                />
              ),
          ),
        )}
      <button
        className="privateToggle layersToggle"
        aria-label="Shared layers"
        aria-haspopup="dialog"
        disabled={paused}
        onClick={() => open()}
      >
        <Layers2 size={15} />
        Layers <b>{layers.length}</b>
      </button>
      <dialog
        ref={dialog}
        className="dialog useful layers"
        aria-labelledby="layers-title"
        onClose={back}
      >
        <div className="stationHeading">
          <h2 id="layers-title">{title}</h2>
          <button
            aria-label="Close layers"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        {error && <p role="alert">{error}</p>}
        {opened ? (
          <>
            <p>
              <b>{maker(opened.found)}</b>
              <br />
              {contents(opened.found.items)} · made {day(opened.found.revision)}
            </p>
            {opened.found.revoked && (
              <p className="warning">
                You revoked this key, so someone else may have made this.
              </p>
            )}
            {verdict(opened.found) && <p>{verdict(opened.found)}</p>}
            {listItems(opened.found.items)}
            <p>
              The signature shows the file wasn't changed. It doesn't show that
              what's in it is true.
            </p>
            <div className="actions">
              <button className="outline" onClick={back}>
                {["new", "update", "differs"].includes(opened.found.state)
                  ? "Cancel"
                  : "Back"}
              </button>
              {["new", "update", "differs"].includes(opened.found.state) && (
                <button
                  className="primary"
                  disabled={busy}
                  onClick={() =>
                    run(() => read(opened.file, "?confirm=true&replace=true"))
                  }
                >
                  {opened.found.state === "new" ? "Add to my map" : "Replace"}
                </button>
              )}
            </div>
          </>
        ) : detail ? (
          <>
            <p>
              <b>{maker(detail)}</b>
              <br />
              {contents(detail.items)} · made {day(detail.revision)}
            </p>
            {listItems(detail.items, !detail.hidden)}
            <div className="actions">
              <button className="outline" onClick={back}>
                All layers
              </button>
              <button
                className="outline"
                disabled={busy}
                onClick={() => change(detail, detail.hidden ? "show" : "hide")}
              >
                {detail.hidden ? <Eye size={15} /> : <EyeOff size={15} />}
                {detail.hidden ? "Show" : "Hide"}
              </button>
              <button
                className="outline"
                disabled={busy}
                onClick={() => {
                  if (confirm("Remove this layer from your map?"))
                    void change(detail, "remove");
                }}
              >
                <Trash2 size={15} />
                Remove
              </button>
            </div>
            {!detail.hidden && (
              <button
                className="primary wide"
                onClick={() => show(detail.items)}
              >
                Show on map
              </button>
            )}
          </>
        ) : making && mine ? (
          <>
            <p className="warning">
              Anyone with the file can read it and pass it on, and see your
              public key. You can't take it back.
            </p>
            <input
              aria-label="Layer name"
              placeholder="Layer name"
              maxLength={60}
              value={making.name}
              onChange={(e) => {
                make({ ...making, name: e.target.value });
                setSaved("");
              }}
            />
            <p>
              Pick what to share. Everything else stays private.
              {chosen.length > 0 && <b> Picked: {contents(chosen)}.</b>}
            </p>
            <div className="placeResults">
              {mine.marks.map((m) => (
                <label className="layerItem" key={m.uid}>
                  <input
                    type="checkbox"
                    checked={making.marks.includes(m.uid)}
                    onChange={(e) => {
                      make({
                        ...making,
                        marks: e.target.checked
                          ? [...making.marks, m.uid]
                          : making.marks.filter((u) => u !== m.uid),
                      });
                      setSaved("");
                    }}
                  />
                  <span>
                    {m.title}
                    <small>{kind(m)}</small>
                  </span>
                </label>
              ))}
              {!mine.marks.length && (
                <p>Save a note or drawing on your private map first.</p>
              )}
            </div>
            {!mine.unlocked && (
              <p>
                Layers are signed. {mine.identity ? "Unlock" : "Create"} your
                identity in Contacts first.
              </p>
            )}
            {saved && (
              <p role="status">
                Saved as {saved}. Hand it over by AirDrop, cable or memory card.
              </p>
            )}
            <div className="actions">
              <button className="outline" onClick={back}>
                All layers
              </button>
              <button
                className="primary"
                disabled={
                  busy ||
                  !mine.unlocked ||
                  !making.name.trim() ||
                  !chosen.length
                }
                onClick={save}
              >
                Save file
              </button>
            </div>
          </>
        ) : (
          <>
            <h3>From other people</h3>
            <div className="placeResults">
              {layers.map((l) => (
                <button key={id(l)} onClick={() => view(id(l))}>
                  <Layers2 size={18} />
                  <span>
                    {l.name}
                    {l.hidden && " (hidden)"}
                    <small>
                      {maker(l)} · {contents(l.items)}
                    </small>
                  </span>
                </button>
              ))}
              {!layers.length && <p>None yet. Open a file someone gave you.</p>}
            </div>
            <label>
              Open a .dialayer file
              <input
                type="file"
                accept=".dialayer"
                disabled={busy}
                onChange={(e) => {
                  const f = e.target.files?.[0];
                  e.currentTarget.value = "";
                  if (f) void run(() => read(f));
                }}
              />
            </label>
            <h3>Yours to share</h3>
            <div className="placeResults">
              {mine?.layers.map((l) => (
                <div className="layerItem" key={l.layer}>
                  <span>
                    {l.name}
                    <small>
                      {l.marks.length} picked · file made {day(l.made)}
                    </small>
                  </span>
                  <button
                    className="outline"
                    onClick={() =>
                      make({ layer: l.layer, name: l.name, marks: l.marks })
                    }
                  >
                    Update
                  </button>
                  <button
                    aria-label={"Stop sharing " + l.name}
                    disabled={busy}
                    onClick={() => {
                      if (
                        confirm(
                          "Stop sharing this layer? Your drawings stay, and so do copies other people have.",
                        )
                      )
                        void run(async () => {
                          await api("layers/forget", { layer: l.layer });
                          await refresh();
                        });
                    }}
                  >
                    <Trash2 size={15} />
                  </button>
                </div>
              ))}
            </div>
            <button
              className="primary wide"
              disabled={!mine}
              onClick={() => {
                warn("");
                make({ layer: "", name: "", marks: [] });
              }}
            >
              Share some of my map
            </button>
            <p className="placesCredit">
              Layers go hand to hand as files, never by radio. They aren't
              reports.
            </p>
          </>
        )}
      </dialog>
    </>
  );
}
