import { useEffect, useState } from "react";
import type { Entry } from "./model";

/** What the map and feed show. Nothing is deleted; the rest is listed under History. */
export type Filters = { hours: number; hidden: string[]; trusted: boolean };
export const everything: Filters = { hours: 0, hidden: [], trusted: false };

/** A distress message is always shown, whatever is set. */
export const shows = (r: Entry, f: Filters, now = Date.now() / 1000) =>
  r.kind === "SOS" ||
  ((!f.hours || now - r.created <= f.hours * 3600) &&
    !f.hidden.includes(r.kind) &&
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
