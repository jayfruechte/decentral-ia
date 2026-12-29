import { useEffect, useRef } from "react";
import type { GeoJSONSource, Map as AtlasMap } from "maplibre-gl";
import { Antenna as AntennaIcon, ChevronRight } from "lucide-react";
import { ago } from "./antenna";
import { distance } from "./drawing";
import type { KnownAntenna } from "./known";

const color = "#6a5a8c";

/** Draws them into the map itself, so thousands stay quick and none can cover a report. */
export function useKnownLayer(
  map: AtlasMap | undefined,
  antennas: KnownAntenna[],
  visible: boolean,
  open: (ids: number[]) => void,
) {
  const opened = useRef(open);
  opened.current = open;
  const on = visible && antennas.length > 0;
  useEffect(() => {
    if (!map) return;
    const data = {
      type: "FeatureCollection" as const,
      features: (on ? antennas : []).map((a) => ({
        type: "Feature" as const,
        properties: { id: a.id, short: a.short, relay: a.relay },
        geometry: { type: "Point" as const, coordinates: [a.lon, a.lat] },
      })),
    };
    const draw = () => {
      const source = map.getSource("known") as GeoJSONSource | undefined;
      if (source) return source.setData(data);
      if (!data.features.length) return;
      map.addSource("known", {
        type: "geojson",
        data,
        cluster: true,
        clusterRadius: 34,
        clusterMaxZoom: 12,
      });
      map.addLayer({
        id: "known-dot",
        type: "circle",
        source: "known",
        paint: {
          "circle-color": ["case", ["has", "point_count"], color, "#fff"],
          "circle-stroke-color": [
            "case",
            ["has", "point_count"],
            "#fff",
            color,
          ],
          "circle-stroke-width": ["case", ["==", ["get", "relay"], true], 4, 2],
          "circle-radius": [
            "case",
            ["has", "point_count"],
            ["step", ["get", "point_count"], 12, 25, 16, 250, 20],
            6,
          ],
        },
      });
      map.addLayer({
        id: "known-name",
        type: "symbol",
        source: "known",
        layout: {
          "text-field": [
            "case",
            ["has", "point_count"],
            ["to-string", ["get", "point_count"]],
            ["get", "short"],
          ],
          "text-font": ["Arial"],
          "text-size": 11,
          "text-offset": [
            "case",
            ["has", "point_count"],
            ["literal", [0, 0]],
            ["literal", [0, 1.4]],
          ],
        },
        paint: {
          "text-color": ["case", ["has", "point_count"], "#fff", "#4a3d66"],
          "text-halo-color": ["case", ["has", "point_count"], color, "#fff"],
          "text-halo-width": 1.3,
        },
      });
    };
    if (map.getSource("known") || map.isStyleLoaded()) draw();
    else map.once("idle", draw);
    return () => {
      map.off("idle", draw);
    };
  }, [map, antennas, on]);
  useEffect(() => {
    if (!map || !on) return;
    const click = (e: { point: { x: number; y: number } }) => {
      if (!map.getLayer("known-dot")) return;
      const { x, y } = e.point;
      const hits = map.queryRenderedFeatures(
        [
          [x - 8, y - 8],
          [x + 8, y + 8],
        ],
        { layers: ["known-dot"] },
      );
      const group = hits.find((f) => f.properties.cluster_id != null);
      if (group && group.geometry.type === "Point") {
        const [lng, lat] = group.geometry.coordinates;
        void (map.getSource("known") as GeoJSONSource)
          .getClusterExpansionZoom(group.properties.cluster_id)
          .then((zoom) => map.easeTo({ center: [lng, lat], zoom }));
      } else if (hits.length)
        opened.current([...new Set(hits.map((f) => Number(f.properties.id)))]);
    };
    map.on("click", click);
    return () => {
      map.off("click", click);
    };
  }, [map, on]);
}

const day = (date: string) => date.slice(0, 10);
export const caution =
  "Listed doesn't mean on, in range or on your channel. These aren't reports.";

export function KnownDetail({ antenna: a }: { antenna: KnownAntenna }) {
  const taken = Date.parse(a.date) / 1000;
  return (
    <div>
      <p>
        <b>Known antenna, not heard by your radio</b>
      </p>
      <p>
        Listed by {a.source} on {day(a.date)}
        {a.heard && taken
          ? `. It was last heard ${ago(a.heard, taken)} at that time.`
          : "."}
      </p>
      <p>
        {a.within
          ? `Approximate · within about ${distance(a.within)}`
          : "It doesn't say how exact this is"}
      </p>
      {a.relay && <p>Set up to pass messages along</p>}
      <code>
        {a.lat.toFixed(5)}, {a.lon.toFixed(5)}
      </code>
      <p>{caution}</p>
    </div>
  );
}

export function KnownList({
  found,
  pick,
}: {
  found: { a: KnownAntenna; miles?: number }[];
  pick: (id: number) => void;
}) {
  return (
    <div className="placeResults">
      {found.map(({ a, miles }) => (
        <button key={a.id} onClick={() => pick(a.id)}>
          <AntennaIcon size={18} color={color} />
          <span>
            {a.name}
            <small>
              {miles != null && miles.toFixed(1) + " mi · "}
              {a.source}, {day(a.date)}
            </small>
          </span>
          <ChevronRight size={16} />
        </button>
      ))}
    </div>
  );
}
