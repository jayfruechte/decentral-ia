import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Map as AtlasMap, Marker, type GeoJSONSource } from "maplibre-gl";
import { Antenna as AntennaIcon, ChevronRight, X } from "lucide-react";
import { age, exact, howExact, old, type Antenna } from "./antenna";
import { circle, M } from "./drawing";
import { nearest, type KnownAntenna, type KnownFile } from "./known";
import { api } from "./model";
import {
  caution,
  KnownDetail,
  KnownList,
  useKnownLayer,
} from "./KnownAntennas";
import { geometry } from "./areas";

function AntennaMarker({
  map,
  antenna: a,
  count,
  open,
}: {
  map: AtlasMap;
  antenna: Antenna;
  count: number;
  open: () => void;
}) {
  const [el] = useState(() => document.createElement("div"));
  useEffect(() => {
    const marker = new Marker({ element: el })
      .setLngLat([a.lon, a.lat])
      .addTo(map);
    return () => {
      marker.remove();
    };
  }, [map, a.lon, a.lat, el]);
  return createPortal(
    <button
      className={
        "antennaMarker" +
        (a.mine ? " mine" : "") +
        (exact(a) ? "" : " vague") +
        (old(a, Date.now() / 1000) ? " old" : "")
      }
      aria-label={
        (a.mine ? "Your radio · " : "Radio · ") +
        a.name +
        (count > 1 ? ` · ${count} radios here` : "")
      }
      title={a.name + "\n" + howExact(a)}
      tabIndex={-1}
      onClick={(e) => {
        e.stopPropagation();
        open();
      }}
    >
      <AntennaIcon size={16} />
      <span>{count > 1 ? count + " radios" : a.short}</span>
    </button>,
    el,
  );
}

export function Antennas({
  map,
  antennas,
  known,
  world,
  setWorld,
  paused,
  connected,
}: {
  map: AtlasMap | undefined;
  antennas: Antenna[];
  /** From the installed maps, and not heard by this radio. */
  known: KnownAntenna[];
  /** The whole public list, if the owner downloaded it. */
  world: KnownFile | null;
  setWorld: (file: KnownFile | null) => void;
  paused: boolean;
  connected: boolean;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const heading = useRef<HTMLHeadingElement>(null);
  const [show, toggle] = useState(true);
  const [active, setActive] = useState(false);
  // Only the radios under one click, or all of them.
  const [near, only] = useState<number[]>();
  const [picked, pick] = useState<number>();
  // Its circle stays on the map after the window closes.
  const [ringed, ring] = useState<number>();
  const [showKnown, toggleKnown] = useState(true);
  const [pickedKnown, pickKnown] = useState<number[]>();
  const visible = show && !paused;
  const detail = antennas.find((a) => a.id === picked);
  const listed = near ? antennas.filter((a) => near.includes(a.id)) : antennas;
  const now = Date.now() / 1000;

  const [busy, hold] = useState(false);
  const [notice, say] = useState("");
  useEffect(() => {
    api("known")
      .then(setWorld)
      .catch(() => undefined);
  }, []);
  async function change(path: string, done: string) {
    hold(true);
    say("");
    try {
      await api(path, {});
      setWorld(await api("known"));
      say(done);
    } catch (e) {
      say(e instanceof Error ? e.message : String(e));
    } finally {
      hold(false);
    }
  }
  useKnownLayer(map, known, showKnown && !paused, (ids) => {
    open();
    pickKnown(ids);
  });
  const chosen = known.filter((a) => pickedKnown?.includes(a.id));
  const center = map?.getCenter().wrap();

  function open(ids?: number[]) {
    pickKnown(undefined);
    only(ids);
    pick(ids?.length === 1 ? ids[0] : undefined);
    ring(ids?.length === 1 ? ids[0] : undefined);
    setActive(true);
    if (!dialog.current?.open) dialog.current?.showModal();
  }
  function openAt(a: Antenna) {
    const at = map!.project([a.lon, a.lat]);
    open(
      antennas
        .filter((o) => {
          const p = map!.project([o.lon, o.lat]);
          return Math.hypot(p.x - at.x, p.y - at.y) < 24;
        })
        .map((o) => o.id),
    );
  }
  useEffect(() => {
    if (active) heading.current?.focus();
  }, [picked, pickedKnown, active]);

  const vague = visible ? antennas.find((a) => a.id === ringed) : undefined;
  const size = vague && !exact(vague) ? vague.within : null;
  useEffect(() => {
    if (!map) return;
    const data = {
      type: "FeatureCollection" as const,
      features:
        vague && size
          ? [
              {
                type: "Feature" as const,
                properties: {},
                geometry: geometry(
                  circle(
                    [vague.lon, vague.lat],
                    [vague.lon, vague.lat + size / M],
                  ).points,
                ),
              },
            ]
          : [],
    };
    const draw = () => {
      const source = map.getSource("antenna") as GeoJSONSource | undefined;
      if (source) return source.setData(data);
      if (!data.features.length) return;
      map.addSource("antenna", { type: "geojson", data });
      map.addLayer({
        id: "antenna-area",
        type: "fill",
        source: "antenna",
        paint: { "fill-color": "#0b5d66", "fill-opacity": 0.1 },
      });
      map.addLayer({
        id: "antenna-edge",
        type: "line",
        source: "antenna",
        paint: {
          "line-color": "#0b5d66",
          "line-width": 2,
          "line-dasharray": [3, 2],
        },
      });
    };
    if (map.getSource("antenna") || map.isStyleLoaded()) draw();
    else map.once("idle", draw);
    return () => {
      map.off("idle", draw);
    };
  }, [map, vague?.lon, vague?.lat, size]);

  // One marker for radios at exactly the same place, which is common when they share only roughly where they are.
  const spots = new Map<string, Antenna[]>();
  for (const a of antennas) {
    const key = a.lat + "," + a.lon;
    spots.set(key, [...(spots.get(key) ?? []), a]);
  }
  return (
    <>
      <button
        className="coverageButton"
        aria-label="Radio antennas"
        aria-haspopup="dialog"
        disabled={!map}
        onClick={() => open()}
      >
        <AntennaIcon size={17} />
        Antennas
        {antennas.length + known.length
          ? " · " + (antennas.length + known.length)
          : ""}
      </button>
      {map &&
        visible &&
        [...spots].map(([key, here]) => (
          <AntennaMarker
            key={key}
            map={map}
            antenna={here[0]}
            count={here.length}
            open={() => openAt(here[0])}
          />
        ))}
      <dialog
        ref={dialog}
        className="dialog useful"
        aria-labelledby="antennas-title"
        onClose={() => setActive(false)}
      >
        <div className="stationHeading">
          <h2 id="antennas-title" tabIndex={-1} ref={heading}>
            {chosen.length
              ? chosen.length === 1
                ? chosen[0].name
                : chosen.length + " known antennas here"
              : detail
                ? detail.name
                : near
                  ? listed.length + " radios here"
                  : "Radio antennas"}
          </h2>
          <button
            aria-label="Close antennas"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        {chosen.length ? (
          <div>
            {chosen.length === 1 ? (
              <KnownDetail antenna={chosen[0]} />
            ) : (
              <KnownList
                found={chosen.map((a) => ({ a }))}
                pick={(id) => pickKnown([id])}
              />
            )}
            <div className="actions">
              <button onClick={() => open()}>Back to list</button>
              {chosen.length === 1 && (
                <button
                  className="primary"
                  onClick={() => {
                    toggleKnown(true);
                    dialog.current?.close();
                    map?.easeTo({
                      center: [chosen[0].lon, chosen[0].lat],
                      zoom: Math.max(13, map.getZoom()),
                      duration: 400,
                    });
                  }}
                >
                  Show on map
                </button>
              )}
            </div>
          </div>
        ) : detail ? (
          <div>
            {detail.mine && (
              <p>
                <b>This station's radio</b>
              </p>
            )}
            <p>{howExact(detail)}</p>
            <p>{age(detail, now)}</p>
            {detail.fixed && <p>Location set by hand by its owner</p>}
            {detail.relay && <p>Set up to pass messages along</p>}
            {detail.internet && <p>Heard over the internet, not by radio</p>}
            <code>
              {detail.lat.toFixed(5)}, {detail.lon.toFixed(5)}
            </code>
            <div className="actions">
              <button
                onClick={() => {
                  pick(undefined);
                  ring(undefined);
                }}
              >
                Back to list
              </button>
              <button
                className="primary"
                onClick={() => {
                  toggle(true);
                  dialog.current?.close();
                  const wide = !exact(detail) && detail.within;
                  map?.easeTo({
                    center: [detail.lon, detail.lat],
                    // Zoomed out far enough to see how far off it could be.
                    zoom: wide
                      ? Math.min(14, Math.max(10, 23 - Math.log2(wide)))
                      : Math.max(14, map.getZoom()),
                    duration: 400,
                  });
                }}
              >
                Show on map
              </button>
            </div>
          </div>
        ) : (
          <>
            <label className="row">
              <b>Show on map</b>
              <input
                type="checkbox"
                checked={show}
                onChange={(e) => toggle(e.target.checked)}
              />
            </label>
            <div className="placeResults">
              {listed.map((a) => (
                <button
                  key={a.id}
                  onClick={() => {
                    pick(a.id);
                    ring(a.id);
                  }}
                >
                  <AntennaIcon size={18} />
                  <span>
                    {a.name}
                    {a.mine && " (yours)"}
                    <small>
                      {howExact(a)} · {age(a, now)}
                    </small>
                  </span>
                  <ChevronRight size={16} />
                </button>
              ))}
              {!listed.length && (
                <p>
                  {connected
                    ? "No radio has shared a location yet. They appear here as they do."
                    : "Connect a radio to see the ones around you."}{" "}
                  A radio without GPS needs a fixed position set in the
                  Meshtastic app.
                </p>
              )}
            </div>
            {near && (
              <button className="outline" onClick={() => only(undefined)}>
                All radios
              </button>
            )}
            {!near && (
              <>
                <h3>
                  Known antennas{known.length ? " · " + known.length : ""}
                </h3>
                {known.length > 0 && (
                  <>
                    <label className="row">
                      <b>Show known antennas</b>
                      <input
                        type="checkbox"
                        checked={showKnown}
                        onChange={(e) => toggleKnown(e.target.checked)}
                      />
                    </label>
                    <p>
                      From a public node map. The closest to the middle of the
                      map are first. {caution}
                    </p>
                    <KnownList
                      found={
                        center ? nearest(known, [center.lng, center.lat]) : []
                      }
                      pick={(id) => pickKnown([id])}
                    />
                  </>
                )}
                <p>
                  {world
                    ? `You have the public list from ${world.source}, ${world.date.slice(0, 10)}.`
                    : "See Meshtastic radios that people around the world chose to list on meshmap.net."}{" "}
                  Getting it needs the internet, once. The site sees that this
                  computer asked, but not where you're looking.
                </p>
                <div className="actions">
                  <button
                    className="outline"
                    disabled={busy}
                    onClick={() =>
                      void change("known", "The list is up to date.")
                    }
                  >
                    {busy
                      ? "Getting the list…"
                      : world
                        ? "Get a newer list"
                        : "Get the public list"}
                  </button>
                  {world && (
                    <button
                      disabled={busy}
                      onClick={() =>
                        void change("known/remove", "The list is gone.")
                      }
                    >
                      Remove it
                    </button>
                  )}
                </div>
                <p role="status">{notice}</p>
              </>
            )}
          </>
        )}
        {!chosen.length && (
          <p className="placesCredit">
            This is where each radio says it is. It isn't a report, and nothing
            here is saved or shared.
          </p>
        )}
      </dialog>
    </>
  );
}
