import { useEffect, useState, type ComponentProps } from "react";
import { Play, Pause } from "lucide-react";
import { Atlas } from "./Atlas";
import { atMoment, spans, startTimeline } from "./timeline";

type Props = Omit<ComponentProps<typeof Atlas>, "lookBack" | "past"> & {
  tab: string;
  hiddenCount: number;
};

export function MapHistory({ tab, rows, hiddenCount, ...props }: Props) {
  const [time, setTime] = useState<ReturnType<typeof startTimeline>>();
  const [playing, play] = useState(false);
  function live() {
    play(false);
    setTime(undefined);
  }
  useEffect(() => {
    live();
    const hide = () => {
      if (document.hidden) live();
    };
    document.addEventListener("visibilitychange", hide);
    window.addEventListener("blur", live);
    return () => {
      document.removeEventListener("visibilitychange", hide);
      window.removeEventListener("blur", live);
    };
  }, [tab, props.selected?.id, props.placing]);
  const start = time ? time.end - time.hours * 3600 : 0;
  const done = time?.moment === time?.end;
  useEffect(() => {
    if (!playing || done) {
      play(false);
      return;
    }
    const timer = setInterval(
      () =>
        setTime(
          (t) =>
            t && {
              ...t,
              moment: Math.min(t.end, t.moment + (t.hours * 3600) / 200),
            },
        ),
      100,
    );
    return () => clearInterval(timer);
  }, [playing, done]);
  const view = time ? atMoment(rows, time.moment) : undefined;
  const stamp =
    time &&
    new Date(time.moment * 1000).toLocaleString(undefined, {
      month: "short",
      day: "numeric",
      hour: "numeric",
      minute: "2-digit",
      second: "2-digit",
    });
  return (
    <div className="mapColumn">
      <Atlas
        {...props}
        rows={view?.pins ?? rows.filter((r) => !r.expired)}
        past={!!time}
        lookBack={() =>
          time ? live() : setTime(startTimeline(rows, Date.now() / 1000))
        }
      />
      {time && view && (
        <div className="timeline" role="region" aria-label="Map history">
          <div className="timeRow">
            <strong>Past map · {stamp}</strong>
            <button onClick={live}>Return to live</button>
          </div>
          <div className="timeRow">
            <button
              aria-label={playing ? "Pause" : "Play"}
              onClick={() => {
                if (done) setTime({ ...time, moment: start });
                play(!playing);
              }}
            >
              {playing ? <Pause size={16} /> : <Play size={16} />}
            </button>
            <input
              aria-label="Map time"
              aria-valuetext={stamp}
              type="range"
              min={start}
              max={time.end}
              step="1"
              value={time.moment}
              onChange={(e) => {
                play(false);
                setTime({ ...time, moment: e.target.valueAsNumber });
              }}
            />
            <select
              aria-label="History span"
              value={time.hours}
              onChange={(e) => {
                const hours = Number(e.target.value);
                play(false);
                setTime({
                  ...time,
                  hours,
                  moment: Math.max(time.moment, time.end - hours * 3600),
                });
              }}
            >
              {spans.map((h, i) => (
                <option key={h} value={h}>
                  {["1 hour", "6 hours", "1 day", "7 days"][i]}
                </option>
              ))}
            </select>
          </div>
          <div>
            {view.pins.length} mapped · {view.later} later ·{" "}
            {hiddenCount > 0 && <b>{hiddenCount} filtered out · </b>}Lists,
            reviews and locations stay current
          </div>
        </div>
      )}
    </div>
  );
}
