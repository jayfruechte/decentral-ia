import { useEffect, useState } from "react";
import type { Entry } from "./model";

/** What the map and feed show. Nothing is deleted; the rest is listed under History. */
export type Filters = {
  hours: number;
  hidden: string[];
  trusted: boolean;
  /** Miles around `center` ([lon, lat]); 0 means anywhere. */
  miles: number;
  center?: [number, number];
};
export const everything: Filters = {
  hours: 0,
  hidden: [],
  trusted: false,
  miles: 0,
};

export const milesBetween = (a: [number, number], b: [number, number]) => {
  const rad = Math.PI / 180;
  const x = (b[0] - a[0]) * rad * Math.cos(((a[1] + b[1]) / 2) * rad);
  return Math.hypot(x, (b[1] - a[1]) * rad) * 3958.8;
};

/** A distress message is always shown, whatever is set. */
export const shows = (r: Entry, f: Filters, now = Date.now() / 1000) =>
  r.kind === "SOS" ||
  ((!f.hours || now - r.created <= f.hours * 3600) &&
    !f.hidden.includes(r.kind) &&
    // A report with no location can't be measured, so it stays.
    (!f.miles ||
      !f.center ||
      r.lon === null ||
      milesBetween(f.center, [r.lon, r.lat!]) <= f.miles) &&
    (!f.trusted || r.trusted));

export function useFilters() {
  const [filters, set] = useState<Filters>(() => {
    try {
      return {
        ...everything,
        ...JSON.parse(localStorage.getItem("filters") || "{}"),
      };
    } catch {
      return everything;
    }
  });
  useEffect(
    () => localStorage.setItem("filters", JSON.stringify(filters)),
    [filters],
  );
  return [filters, set] as const;
}
