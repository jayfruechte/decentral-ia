import { useState } from "react";
import { types, type Entry } from "./model";
type Save = (payload: object) => void;
export const verdict = (e: Entry) =>
  e.status === "Accepted" ? "Accepted · Unverified" : e.status;
const durations = [0, 1, 3, 6, 12, 24, 72, 168];
const choices = durations.map((n) => (
  <option key={n} value={n}>
    {n === 0
      ? "Until declined"
      : n >= 24
        ? n / 24 + " day" + (n > 24 ? "s" : "")
        : n + " hour" + (n > 1 ? "s" : "")}
  </option>
));
const hours = (value: string) => (value === "" ? null : Number(value));

export function ExpirySettings({
  policy,
  save,
}: {
  policy: Record<string, number>;
  save: Save;
}) {
  const [category, choose] = useState("ALL");
  return (
    <fieldset className="retention">
      <legend>Report expiry</legend>
      <select
        aria-label="Expiry category"
        value={category}
        onChange={(e) => choose(e.target.value)}
      >
        <option value="ALL">All reports</option>
        {Object.keys(types)
          .filter((k) => k !== "SOS")
          .map((k) => (
            <option key={k} value={k}>
              {types[k].label}
            </option>
          ))}
        <option value="OTHER">Other tags</option>
      </select>
      <select
        aria-label="Expiry duration"
        value={policy[category] ?? (category === "ALL" ? 0 : "")}
        onChange={(e) => save({ category, hours: hours(e.target.value) })}
      >
        {category !== "ALL" && <option value="">Use all reports</option>}
        {choices}
      </select>
      <p>
        From receipt. Expired reports stay in Expired. Distress messages always
        stay on the map.
      </p>
    </fieldset>
  );
}
export function ReportExpiry({ entry, save }: { entry: Entry; save: Save }) {
  return (
    <details className="retention">
      <summary>
        {entry.expires
          ? (entry.expired ? "Expired " : "Expires ") +
            new Date(entry.expires * 1000).toLocaleString()
          : "Expiry off"}
      </summary>
      <label>
        Keep from now
        <select
          value={
            entry.keep_until == null
              ? ""
              : entry.keep_until === 0
                ? "0"
                : "custom"
          }
          onChange={(e) =>
            save({ rid: entry.id, hours: hours(e.target.value) })
          }
        >
          <option value="">Use category setting</option>
          {entry.keep_until ? (
            <option value="custom" disabled>
              Custom deadline
            </option>
          ) : null}
          {choices}
        </select>
      </label>
    </details>
  );
}
