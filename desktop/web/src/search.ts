import type { Entry } from "./model";

// Search display text only. The stored report and its signed bytes stay intact.
const fold = (value: string) => value.normalize("NFC").toLowerCase();

export function reportSearch(query: string, title: (kind: string) => string) {
  const terms = fold(query).split(/\s+/).filter(Boolean);
  return (entry: Entry) => {
    if (!terms.length) return true;
    const text = fold(
      [
        title(entry.kind),
        entry.body,
        entry.detail,
        entry.location,
        entry.callsign,
        entry.review,
        entry.followUps?.map((f) => f.details).join(" "),
      ].join(" "),
    );
    return terms.every((term) => text.includes(term));
  };
}
