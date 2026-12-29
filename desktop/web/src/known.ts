import type { Antenna } from "./antenna.ts";
import { milesBetween } from "./filters.ts";

/** What a public node map said about one radio when an offline map was made. */
export type KnownAntenna = {
  id: number;
  name: string;
  short: string;
  lat: number;
  lon: number;
  within: number | null;
  relay: boolean;
  heard: number | null;
  source: string;
  date: string;
};
export type KnownFile = {
  source: string;
  date: string;
  antennas: Omit<KnownAntenna, "source" | "date">[];
};

/** Several maps together. The newest file wins, and your own radio's word beats all of them. */
export function known(
  files: (KnownFile | null | undefined)[],
  heard: Antenna[],
) {
  const own = new Set(heard.map((a) => a.id));
  const found = new Map<number, KnownAntenna>();
  const dated = files.filter((f) => !!f);
  dated.sort((a, b) => (Date.parse(a.date) || 0) - (Date.parse(b.date) || 0));
  for (const { source, date, antennas } of dated)
    for (const a of antennas)
      if (!own.has(a.id)) found.set(a.id, { ...a, source, date });
  return [...found.values()];
}

export function nearest(
  list: KnownAntenna[],
  center: [number, number],
  most = 25,
) {
  return list
    .map((a) => ({ a, miles: milesBetween(center, [a.lon, a.lat]) }))
    .sort((x, y) => x.miles - y.miles)
    .slice(0, most);
}
