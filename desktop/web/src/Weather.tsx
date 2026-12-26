import { useEffect, useRef, useState } from "react";
import { CloudLightning, TriangleAlert, X } from "lucide-react";
import type { GeoJSONSource, Map as Atlas } from "maplibre-gl";
import { api } from "./model";

type Alert = {
  key: string;
  event: string;
  title: string;
  until: number;
  counties: string[];
  everywhere: boolean;
  test: boolean;
  source: "receiver" | "mesh" | "online";
  /** Storm outlines, when the Weather Service gave them online. */
  areas: [number, number][][];
  unlisted: boolean;
  /** Delivery state, or empty if it wasn't for sending. */
  sent: string;
  more: number;
  drill: boolean;
};
type Settings = {
  channel: string;
  counties: string[];
  events: string[];
  listen: boolean;
  send: boolean;
  online: boolean;
};
export type WeatherStatus = {
  settings: Settings;
  status: string;
  problem: string;
  canSend: boolean;
  pretend: boolean;
  audio: number | null;
  last: { title: string; heard: number } | null;
  quiet: boolean;
  alerts: Alert[];
  checked: number | null;
  onlineProblem: string;
};
type Counties = Record<string, { name: string; rings: [number, number][][] }>;
const channels = [
  "162.400",
  "162.425",
  "162.450",
  "162.475",
  "162.500",
  "162.525",
  "162.550",
];
const choices: Record<string, string> = {
  TOR: "Tornado Warning",
  SVR: "Severe Thunderstorm Warning",
  FFW: "Flash Flood Warning",
  EWW: "Extreme Wind Warning",
  SQW: "Snow Squall Warning",
  EVI: "Evacuation Immediate",
  SPW: "Shelter in Place Warning",
  CDW: "Civil Danger Warning",
  TOE: "911 Telephone Outage",
  TOA: "Tornado Watch",
  SVA: "Severe Thunderstorm Watch",
  FLW: "Flood Warning",
  BZW: "Blizzard Warning",
  WSW: "Winter Storm Warning",
  HWW: "High Wind Warning",
  HMW: "Hazardous Materials Warning",
  CAE: "Child Abduction Emergency",
};
const time = (seconds: number) =>
  new Date(seconds * 1000).toLocaleString([], {
    weekday: "short",
    hour: "numeric",
    minute: "2-digit",
  });
const red = "#c0262d";
const color = (a: Alert) =>
  /Warning|Immediate/.test(a.title) ? red : "#b36b00";

export function Weather({
  map,
  status,
  refresh,
}: {
  map?: Atlas;
  status: WeatherStatus;
  refresh: () => Promise<void>;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [counties, setCounties] = useState<Counties>({});
  const [draft, setDraft] = useState<Settings>(status.settings);
  const [adding, setAdding] = useState("");
  const [error, warn] = useState("");
  const [busy, hold] = useState(false);
  const active = status.alerts.filter((a) => !a.test);
  const drawn = JSON.stringify(active.map((a) => [a.key, a.counties, a.everywhere, a.areas]));

  useEffect(() => {
    api("weather/counties")
      .then(setCounties)
      .catch(() => warn("Cannot read the county map."));
  }, []);
  useEffect(() => {
    if (!map) return;
    // One outline a county, and a warning beats a watch.
    const worst = new Map<string, string>();
    for (const a of active.filter((a) => !a.areas.length))
      for (const c of a.everywhere ? Object.keys(counties) : a.counties)
        if (color(a) === red || !worst.has(c)) worst.set(c, color(a));
    const data = {
      type: "FeatureCollection" as const,
      features: [...worst]
        .filter(([c]) => counties[c]?.rings.length)
        // Warnings last, so their shared borders stay red.
        .sort((a, b) => Number(a[1] === red) - Number(b[1] === red))
        .map(([c, shade]) => ({
          type: "Feature" as const,
          properties: { color: shade, storm: false },
          geometry: {
            type: "MultiPolygon" as const,
            coordinates: counties[c].rings.map((ring) => [ring]),
          },
        }))
        .concat(
          active
            .filter((a) => a.areas.length)
            .map((a) => ({
              type: "Feature" as const,
              properties: { color: color(a), storm: true },
              geometry: {
                type: "MultiPolygon" as const,
                coordinates: a.areas.map((ring) => [ring]),
              },
            })),
        ),
    };
    function draw() {
      const source = map!.getSource("weather") as GeoJSONSource | undefined;
      if (source) return source.setData(data);
      if (!data.features.length) return;
      map!.addSource("weather", { type: "geojson", data });
      const under = map!.getLayer("measure-fill") ? "measure-fill" : undefined;
      map!.addLayer(
        {
          id: "weather-fill",
          type: "fill",
          source: "weather",
          paint: { "fill-color": ["get", "color"], "fill-opacity": ["case", ["get", "storm"], 0.15, 0.03] },
        },
        under,
      );
      map!.addLayer(
        {
          id: "weather-line",
          type: "line",
          source: "weather",
          paint: { "line-color": ["get", "color"], "line-width": 4 },
        },
        under,
      );
    }
    if (map.getSource("weather") || map.isStyleLoaded()) draw();
    else map.once("idle", draw);
    return () => {
      map.off("idle", draw);
    };
  }, [map, counties, drawn]);

  const names = (a: Alert) =>
    a.everywhere
      ? "All of Iowa"
      : (a.counties.map((c) => counties[c]?.name ?? c).join(", ") ||
          "Outside Iowa") + (a.more ? ` +${a.more} more` : "");
  const delivery = (a: Alert) =>
    !a.sent
      ? ""
      : ["Handed to radio", "Simulated"].includes(a.sent)
        ? " · Sent to the mesh"
        : ["Queued", "Approved", "Sending"].includes(a.sent)
          ? " · Waiting to send"
          : ` · Sending: ${a.sent}`;
  async function save() {
    hold(true);
    warn("");
    try {
      await api("weather", draft);
      await refresh();
      dialog.current?.close();
    } catch (e) {
      warn(e instanceof Error ? e.message : String(e));
    } finally {
      hold(false);
    }
  }
  const failing =
    status.settings.listen && (status.problem || status.quiet)
      ? status.problem ||
        "No alert or weekly test heard in over a week. Check the antenna."
      : "";
  return (
    <>
      <button
        className="coverageButton"
        aria-haspopup="dialog"
        aria-label="Weather radio"
        onClick={() => {
          setDraft(status.settings);
          warn("");
          dialog.current?.showModal();
        }}
      >
        <CloudLightning size={16} />
        Weather
        {status.settings.listen && (
          <b className={failing ? "failing" : ""}>{failing ? "Problem" : "On"}</b>
        )}
      </button>
      {!!active.length && (
        <div className="weatherBanner" role="alert">
          {active.slice(0, 3).map((a) => (
            <div key={a.key} style={{ borderColor: color(a) }}>
              <TriangleAlert size={18} color={color(a)} />
              <span>
                <b>
                  {a.drill && "DRILL · "}
                  {a.title} until {time(a.until)}
                </b>
                <br />
                {names(a)} ·{" "}
                {a.drill
                  ? "Practice only, nothing is happening"
                  : a.source === "receiver"
                  ? "Heard on weather radio"
                  : a.source === "online"
                  ? "From weather.gov"
                  : "Passed along on the mesh, not verified"}
              </span>
            </div>
          ))}
          {active.length > 3 && <p>{active.length - 3} more in Weather</p>}
        </div>
      )}
      <dialog
        ref={dialog}
        className="dialog reception weatherDialog"
        aria-labelledby="weatherTitle"
      >
        <div className="stationHeading">
          <h2 id="weatherTitle">Weather radio</h2>
          <button
            aria-label="Close weather radio"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        <p className="weatherWarning">
          <b>Experimental.</b> Alerts can be missed or late. Keep a real weather
          radio and your phone's emergency alerts on.
        </p>
        <p role="status">
          <b>{status.status}</b>
          {status.last
            ? ` · Last heard: ${status.last.title}, ${time(status.last.heard)}`
            : status.settings.listen
              ? " · Nothing decoded yet. Stations send a test most Wednesdays."
              : ""}
        </p>
        {failing && <p role="alert">{failing}</p>}
        {status.alerts.map((a) => (
          <div className="regionRow" key={a.key}>
            <b>
              {a.drill && "DRILL · "}
              {a.title}
            </b>{" "}
            until {time(a.until)}
            <p>
              {names(a)}
              {a.test ? " · Test, not sent" : delivery(a)}
              {a.source === "online" && " · From weather.gov, not sent"}
              {a.unlisted &&
                " · weather.gov no longer lists this. It may have been cancelled."}
            </p>
          </div>
        ))}
        <label>
          <input
            type="checkbox"
            checked={draft.listen}
            onChange={(e) => setDraft({ ...draft, listen: e.target.checked })}
          />{" "}
          Listen with a USB receiver
        </label>
        <label>
          Channel{" "}
          <select
            value={draft.channel}
            onChange={(e) => setDraft({ ...draft, channel: e.target.value })}
          >
            {channels.map((c) => (
              <option key={c} value={c}>
                {c} MHz{c === "162.550" ? " · Des Moines" : ""}
              </option>
            ))}
          </select>
        </label>
        <label>
          <input
            type="checkbox"
            checked={draft.send}
            disabled={!status.canSend}
            onChange={(e) => setDraft({ ...draft, send: e.target.checked })}
          />{" "}
          Send alerts to the mesh automatically
        </label>
        <p>
          {status.canSend
            ? "Everyone on your channel gets them. Only the counties and alerts below are sent, and never tests."
            : "Connect a mesh radio to send alerts."}
        </p>
        <label>
          <input
            type="checkbox"
            checked={draft.online}
            onChange={(e) => setDraft({ ...draft, online: e.target.checked })}
          />{" "}
          Get storm outlines from weather.gov
        </label>
        <p>
          Asks about all of Iowa once a minute when there's internet. Alerts found
          only online are shown here and never sent.
          {status.settings.online &&
            (status.onlineProblem
              ? " " + status.onlineProblem
              : status.checked
                ? ` Last checked ${time(status.checked)}.`
                : "")}
        </p>
        <b>Counties</b>
        <div className="chips">
          {draft.counties.map((c) => (
            <button
              key={c}
              aria-label={"Remove " + (counties[c]?.name ?? c)}
              onClick={() =>
                setDraft({
                  ...draft,
                  counties: draft.counties.filter((x) => x !== c),
                })
              }
            >
              {counties[c]?.name ?? c} <X size={13} />
            </button>
          ))}
          <select
            aria-label="Add a county"
            value={adding}
            onChange={(e) => {
              setDraft({
                ...draft,
                counties: [...draft.counties, e.target.value],
              });
              setAdding("");
            }}
          >
            <option value="">Add a county</option>
            {Object.entries(counties)
              .filter(([c]) => !draft.counties.includes(c))
              .map(([c, v]) => (
                <option key={c} value={c}>
                  {v.name}
                </option>
              ))}
          </select>
        </div>
        <b>Alerts to send</b>
        <div className="weatherEvents">
          {Object.entries(choices).map(([code, name]) => (
            <label key={code}>
              <input
                type="checkbox"
                checked={draft.events.includes(code)}
                onChange={(e) =>
                  setDraft({
                    ...draft,
                    events: e.target.checked
                      ? [...draft.events, code]
                      : draft.events.filter((x) => x !== code),
                  })
                }
              />{" "}
              {name}
            </label>
          ))}
        </div>
        <p>
          Without weather.gov, the map outlines whole counties, not a storm's path.
          Listening needs
          rtl_fm and multimon-ng installed on this computer.
        </p>
        {error && <p role="alert">{error}</p>}
        <button className="primary wide" disabled={busy} onClick={save}>
          Save
        </button>
      </dialog>
    </>
  );
}
