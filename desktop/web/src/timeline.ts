import type { Entry } from "./model";
export const spans = [1, 6, 24, 168];

export function startTimeline(rows: Entry[], end: number) {
  const oldest = rows.reduce((t, row) => Math.min(t, row.created), end);
  return {
    end,
    moment: end,
    hours: spans.find((h) => end - oldest <= 3600 * h) ?? 168,
  };
}

// The sender's claimed observation time is not the local arrival time.
export function atMoment(rows: Entry[], moment: number) {
  let later = 0;
  const pins = rows.filter((r) => {
    if (r.kind === "SOS") return true;
    if (r.created > moment) {
      later++;
      return false;
    }
    return r.expires == null || r.expires >= moment;
  });
  return { pins, later };
}
