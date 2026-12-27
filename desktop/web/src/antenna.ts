import { distance } from "./drawing.ts";

/** Where a radio on the mesh says it is. */
export type Antenna = {
  id: number;
  name: string;
  short: string;
  lat: number;
  lon: number;
  /** Meters it could be off; null when the radio doesn't say. */
  within: number | null;
  placed: number | null;
  heard: number | null;
  fixed: boolean;
  relay: boolean;
  internet: boolean;
  mine: boolean;
};

const DAY = 86400;
/** Smaller than this isn't worth a circle or a warning. */
const EXACT = 25;

export const exact = (a: Antenna) => a.within !== null && a.within <= EXACT;

export function howExact(a: Antenna) {
  if (a.within === null) return "It doesn't say how exact this is";
  return exact(a)
    ? "Exact location"
    : `Approximate · within about ${distance(a.within)}`;
}

export function ago(then: number, now: number) {
  const s = Math.max(0, now - then);
  const say = (n: number, unit: string) =>
    `${n} ${unit}${n === 1 ? "" : "s"} ago`;
  if (s < 90) return "just now";
  if (s < 90 * 60) return say(Math.round(s / 60), "minute");
  if (s < 36 * 3600) return say(Math.round(s / 3600), "hour");
  return say(Math.round(s / DAY), "day");
}

/** When it was there, or failing that when it was last heard. */
export function age(a: Antenna, now: number) {
  if (a.placed) return "Location from " + ago(a.placed, now);
  if (a.heard) return `Radio heard ${ago(a.heard, now)} · location age unknown`;
  return "Location age unknown";
}

export function old(a: Antenna, now: number) {
  const seen = a.placed ?? a.heard;
  return !seen || now - seen > DAY;
}
