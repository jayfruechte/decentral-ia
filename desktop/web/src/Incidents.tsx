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

import { milesBetween } from "./filters";
import { category } from "./model";

export function Grouping({
  entry: r,
  entries,
  pick,
  save,
}: {
  entry: Entry;
  entries: Entry[];
  pick: (e: Entry) => void;
  save: Save;
}) {
  const active = (e: Entry) =>
    e.lat != null &&
    !e.expired &&
    e.status !== "Declined" &&
    e.kind !== "SOS" &&
    e.kind !== "CHAT";
  const members = entries.filter(
    (e) => r.incident && r.incident === e.incident && e.id !== r.id,
  );
  const distance = (e: Entry) =>
    milesBetween([r.lon!, r.lat!], [e.lon!, e.lat!]);
  const options = active(r)
    ? entries
        .filter((e) => active(e) && e.id !== r.id && !members.includes(e))
        .sort((a, b) => distance(a) - distance(b))
    : [];
  const candidates = options.filter((e) => r.suggestions?.includes(e.id));
  const label = (e: Entry) =>
    category(e.kind).label +
    " · " +
    (e.detail || e.location) +
    " · " +
    new Date(e.created * 1000).toLocaleString();
  const act = (action: string, other?: number) =>
    save({ rid: r.id, action, other });
  if (!members.length && !options.length) return null;
  return (
    <div className="related">
      {members.length > 0 && (
        <>
          <strong>Grouped on this map</strong>
          {r.sources && <GroupSources counts={r.sources} />}
          {members.map((e) => (
            <button key={e.id} onClick={() => pick(e)}>
              {label(e)} · {e.expired ? "Expired" : verdict(e)}
            </button>
          ))}
          <button className="outline" onClick={() => act("remove")}>
            Remove from group
          </button>
        </>
      )}
      {candidates.map((e) => (
        <div key={e.id}>
          <strong>Same incident?</strong>
          <button onClick={() => pick(e)}>
            {label(e)}
            {e.incident ? " (group)" : ""}
          </button>
          <div className="actions">
            <button className="outline" onClick={() => act("group", e.id)}>
              Group them
            </button>
            <button className="outline" onClick={() => act("apart", e.id)}>
              Not the same
            </button>
          </div>
        </div>
      ))}
      {options.length > 0 && (
        <details>
          <summary>Group with another report</summary>
          <p>
            Only on this map. Each report keeps its pin, review, source and
            expiry.
          </p>
          {options.map((e) => (
            <button
              key={e.id}
              onClick={() => {
                if (confirm("Group these reports and any linked reports?"))
                  act("group", e.id);
              }}
            >
              {label(e)} · {distance(e).toFixed(2)} mi
            </button>
          ))}
        </details>
      )}
    </div>
  );
}

function GroupSources({ counts }: { counts: NonNullable<Entry["sources"]> }) {
  const { mine, contacts, other, radios, revoked, unidentified } = counts;
  const parts = [
    mine && "you",
    contacts && contacts + (contacts === 1 ? " contact" : " contacts"),
    other && other + " other app-signed",
    radios &&
      radios +
        (radios === 1
          ? " radio without an app key"
          : " radios without app keys"),
  ].filter(Boolean);
  return (
    <div className="groupSources">
      <b>{sourceTotal(counts)}</b>
      {parts.length > 0 && <div>{parts.join(" · ")}</div>}
      {revoked > 0 && (
        <div>
          Excluded {revoked} revoked {revoked === 1 ? "key" : "keys"}
        </div>
      )}
      {unidentified > 0 && (
        <div>Excluded {unidentified} without sender information</div>
      )}
      <small>
        Counts keys and radios across this group. One person may use several.
      </small>
    </div>
  );
}

export function sourceTotal(counts: NonNullable<Entry["sources"]>) {
  const total =
    Number(counts.mine) + counts.contacts + counts.other + counts.radios;
  return total + (total === 1 ? " source" : " sources");
}
