import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Map as AtlasMap, Marker } from "maplibre-gl";
import {
  Hospital,
  Siren,
  Pill,
  Library,
  GlassWater,
  X,
  MapPinned,
  ChevronRight,
} from "lucide-react";
import { milesBetween } from "./filters";
import data from "./useful.json";

const categories = {
  hospital: [
    Hospital,
    "Hospitals",
    "Hospital",
    "Some hospitals have no emergency department.",
  ],
  fire_station: [
    Siren,
    "Fire stations",
    "Fire station",
    "Crews may be out or the station unstaffed.",
  ],
  pharmacy: [Pill, "Pharmacies", "Pharmacy", "Opening hours are unavailable."],
  library: [Library, "Libraries", "Library", "Opening hours are unavailable."],
  drinking_water: [
    GlassWater,
    "Drinking water",
    "Water point",
    "Outdoor taps may be shut off. This map cannot confirm water quality.",
  ],
} as const;
type Kind = keyof typeof categories;
export type Place = {
  kind: Kind;
  name?: string;
  lat: number;
  lon: number;
  address?: string;
  phone?: string;
};

const kinds = Object.keys(categories) as Kind[];
const title = (p: Place) => p.name || categories[p.kind][2];
const point = (p: Place): [number, number] => [p.lon, p.lat];

function PlaceMarker({
  map,
  place,
  open,
}: {
  map: AtlasMap;
  place: Place;
  open: () => void;
}) {
  const [el] = useState(() => document.createElement("div"));
  useEffect(() => {
    const marker = new Marker({ element: el })
      .setLngLat(point(place))
      .addTo(map);
    return () => {
      marker.remove();
    };
  }, [map, place, el]);
  const Icon = categories[place.kind][0];
  return createPortal(
    <button
      className="usefulMarker"
      aria-label={"Place · " + title(place)}
      title={title(place)}
      tabIndex={-1}
      onClick={(e) => {
        e.stopPropagation();
        open();
      }}
    >
      <Icon size={16} />
    </button>,
    el,
  );
}

export function Places({
  map,
  paused,
  extra,
}: {
  map: AtlasMap | undefined;
  paused: boolean;
  extra: Place[];
}) {
  const places = [...(data.places as Place[]), ...extra];
  const dialog = useRef<HTMLDialogElement>(null);
  const [shown, setShown] = useState<Kind[]>([]);
  const [center, setCenter] = useState<[number, number]>([0, 0]);
  const [detail, select] = useState<Place>();
  const [query, search] = useState("");
  const [active, setActive] = useState(false);
  const heading = useRef<HTMLHeadingElement>(null);
  function open(p?: Place) {
    if (!map) return;
    setCenter(map.getCenter().toArray());
    search("");
    select(p);
    setActive(true);
    dialog.current?.showModal();
  }
  useEffect(() => {
    if (active) heading.current?.focus();
  }, [detail, active]);
  const nearby = active
    ? places
        .filter((p) => !shown.length || shown.includes(p.kind))
        .filter((p) =>
          [title(p), p.address, categories[p.kind][1]]
            .join(" ")
            .toLowerCase()
            .includes(query.trim().toLowerCase()),
        )
        .map((p) => ({ p, miles: milesBetween(center, point(p)) }))
        .sort((a, b) => a.miles - b.miles)
        .slice(0, 25)
    : [];
  return (
    <>
      <button
        className="coverageButton"
        aria-label="Useful places"
        aria-haspopup="dialog"
        onClick={() => open()}
        disabled={!map}
      >
        <MapPinned size={17} />
        Places{shown.length ? " · " + shown.length : ""}
      </button>
      {map &&
        !paused &&
        places.map(
          (p, i) =>
            shown.includes(p.kind) && (
              <PlaceMarker key={i} place={p} map={map} open={() => open(p)} />
            ),
        )}
      <dialog
        className="dialog useful"
        ref={dialog}
        aria-labelledby="useful-title"
        onClose={() => setActive(false)}
      >
        <div className="stationHeading">
          <h2 id="useful-title" tabIndex={-1} ref={heading}>
            {detail ? categories[detail.kind][2] : "Useful places"}
          </h2>
          <button
            aria-label="Close places"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        {detail ? (
          <div>
            <h3>{title(detail)}</h3>
            {detail.address && <p>{detail.address}</p>}
            {detail.phone && <p>{detail.phone}</p>}
            <code>
              {detail.lat.toFixed(5)}, {detail.lon.toFixed(5)}
            </code>
            <p>{categories[detail.kind][3]}</p>
            <div className="actions">
              <button onClick={() => select(undefined)}>Back to list</button>
              <button
                className="primary"
                onClick={() => {
                  if (!shown.includes(detail.kind))
                    setShown([...shown, detail.kind]);
                  dialog.current?.close();
                  map?.easeTo({
                    center: point(detail),
                    zoom: Math.max(15, map.getZoom()),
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
            <div className="row">
              <b>Show on map</b>
              <button disabled={!shown.length} onClick={() => setShown([])}>
                Hide all
              </button>
            </div>
            <div className="placeKinds">
              {kinds.map((k) => {
                const [Icon, name] = categories[k];
                return (
                  <button
                    key={k}
                    aria-pressed={shown.includes(k)}
                    onClick={() =>
                      setShown(
                        shown.includes(k)
                          ? shown.filter((v) => v !== k)
                          : [...shown, k],
                      )
                    }
                  >
                    <Icon size={16} />
                    {name}
                  </button>
                );
              })}
            </div>
            <input
              type="search"
              aria-label="Search useful places"
              placeholder="Name or address"
              value={query}
              onChange={(e) => search(e.target.value)}
            />
            <p>
              Up to 25 nearest the map center ·{" "}
              {shown.length ? "Selected categories" : "All categories"}
            </p>
            <div className="placeResults">
              {nearby.map(({ p, miles }, i) => {
                const Icon = categories[p.kind][0];
                return (
                  <button key={i} onClick={() => select(p)}>
                    <Icon size={18} />
                    <span>
                      {title(p)}
                      <small>
                        {miles.toFixed(1)} mi ·{" "}
                        {p.address || categories[p.kind][2]}
                      </small>
                    </span>
                    <ChevronRight size={16} />
                  </button>
                );
              })}
              {!nearby.length && (
                <p>No matching places. Try another name or category.</p>
              )}
            </div>
          </>
        )}
        <p className="placesCredit">
          Offline · © OpenStreetMap contributors ·{" "}
          {extra.length ? "Multiple map dates" : data.dataDate.slice(0, 10)}.
          Listings may be incomplete and do not confirm availability.
        </p>
      </dialog>
    </>
  );
}
