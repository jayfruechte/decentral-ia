import { types } from "./model";
import { everything, type Filters } from "./filters";

export function FilterPanel({
  value,
  change,
  middle,
}: {
  value: Filters;
  change: (f: Filters) => void;
  middle: () => [number, number];
}) {
  const on =
    value.hours > 0 ||
    value.hidden.length > 0 ||
    value.trusted ||
    value.miles > 0;
  return (
    <details className="filterpanel">
      <summary>Filters{on ? " · on" : ""}</summary>
      <label>
        Keep on the map for
        <select
          value={value.hours}
          onChange={(e) => change({ ...value, hours: Number(e.target.value) })}
        >
          <option value={0}>Until declined</option>
          <option value={6}>6 hours</option>
          <option value={24}>1 day</option>
          <option value={72}>3 days</option>
        </select>
      </label>
      <label>
        Only within
        <select
          value={value.miles}
          onChange={(e) =>
            change({
              ...value,
              miles: Number(e.target.value),
              center: value.center ?? middle(),
            })
          }
        >
          <option value={0}>Anywhere</option>
          {[1, 2, 5, 10].map((m) => (
            <option value={m} key={m}>
              {m} {m === 1 ? "mile" : "miles"}
            </option>
          ))}
        </select>
      </label>
      {value.miles > 0 && (
        <button onClick={() => change({ ...value, center: middle() })}>
          Measure from the middle of the map
        </button>
      )}
      <label className="check">
        <input
          type="checkbox"
          checked={value.trusted}
          onChange={(e) => change({ ...value, trusted: e.target.checked })}
        />
        Only signed by me and my contacts
      </label>
      {Object.keys(types)
        .filter((k) => k !== "SOS" && k !== "CHAT")
        .map((k) => (
          <label className="check" key={k}>
            <input
              type="checkbox"
              checked={!value.hidden.includes(k)}
              onChange={(e) =>
                change({
                  ...value,
                  hidden: e.target.checked
                    ? value.hidden.filter((h) => h !== k)
                    : [...value.hidden, k],
                })
              }
            />
            {types[k].label}
          </label>
        ))}
      <p>Nothing is deleted. Distress messages are always shown.</p>
      {on && (
        <button onClick={() => change(everything)}>Show everything</button>
      )}
    </details>
  );
}
