import { ReportFiles } from "./ReportFiles";
import { BitcoinRelay } from "./BitcoinRelay";
import { metro } from "./Regions";
import { FollowUps } from "./FollowUps";
import { SharedChecks } from "./SharedChecks";
import { roleText } from "./Roles";
import {
  Grouping,
  sourceTotal,
  ExpirySettings,
  ReportExpiry,
  verdict,
} from "./Incidents";
import { useState, useEffect, useRef } from "react";
import { createRoot } from "react-dom/client";
import {
  Radio,
  Plus,
  Search,
  MessagesSquare,
  Inbox,
  MapPin,
  Check,
  X,
  ChevronLeft,
  LocateFixed,
  Send,
  Archive,
  Undo2,
  ArrowUpRight,
  RadioTower,
} from "lucide-react";
import "@fontsource-variable/inter/index.css";
import {
  api,
  category,
  clock,
  nameCategories,
  types,
  type Entry,
  type State,
} from "./model";
import { Categories } from "./Categories";
import { Sync } from "./Sync";
import { Contacts, displayKey } from "./Contacts";
import { MapHistory } from "./MapHistory";
import { reportSearch } from "./search";
import { shows, useFilters } from "./filters";
import { FilterPanel } from "./FilterPanel";
import "./style.css";

// The part of a passed-along weather alert meant for software. It covers counties, so it needs no pin.
const alert = / \[SAME [^\]]+\](?= \[D1:[0-9a-f]{32}\]$|$)/;

function App() {
  const [signing, sign] = useState(false);
  const [data, set] = useState<State>({
    entries: [],
    status: "Starting",
    demo: false,
    testMesh: false,
    radio: false,
    channel: 0,
  });
  const [tab, show] = useState("Reports"),
    [filter, narrow] = useState("All"),
    [search, find] = useState(""),
    [id, select] = useState<number>();
  const [kind, tag] = useState("FIRE"),
    [place, locate] = useState(""),
    [note, write] = useState(""),
    [chat, say] = useState(""),
    [chatPlace, locateChat] = useState("");
  const [error, warn] = useState(""),
    [busy, hold] = useState(false),
    [placing, mark] = useState(false),
    [transmit, send] = useState(false);
  const station = useRef<HTMLDialogElement>(null);
  const selectedId = useRef(id);
  selectedId.current = id;
  const sequence = useRef(0);
  const refresh = async () => {
    const token = ++sequence.current;
    const target = selectedId.current;
    const result = await api(target ? "state?selected=" + target : "state");
    if (token === sequence.current) {
      nameCategories(result.categories ?? []);
      set(result);
    }
  };
  useEffect(() => {
    const poll = () => refresh().catch(() => warn("Station disconnected."));
    poll();
    const t = setInterval(poll, 2500);
    return () => clearInterval(t);
  }, [id]);
  const entries = data.entries,
    selected = entries.find((e) => e.id === id);
  const reviewNote = useRef<HTMLInputElement>(null);
  const [filters, filterBy] = useFilters();
  const middle = useRef<[number, number]>([-93.626, 41.592]);
  // A deleted category's settings go too, so adding it again can't quietly hide reports.
  const known = data.categories && Object.keys(types).join();
  useEffect(() => {
    if (!known) return;
    const hidden = filters.hidden.filter((k) => k in types);
    if (hidden.length < filters.hidden.length) filterBy({ ...filters, hidden });
    if (!(kind in types)) tag("FIRE");
  }, [known]);
  const available = entries.filter(
    (e) => e.kind !== "CHAT" && e.status !== "Declined",
  );
  const expired = available.filter((e) => e.expired);
  const current = available.filter((e) => !e.expired);
  const reports = current.filter((e) => shows(e, filters));
  const history = current.filter((e) => !shows(e, filters));
  // With nothing left in History its button goes away, so don't stay on it.
  useEffect(() => {
    if (
      (filter === "Expired" && !expired.length) ||
      (filter === "History" && !history.length)
    )
      narrow("All");
  }, [filter, history.length, expired.length]);
  const queue = reports.filter(
    (e) => e.lon === null && !(e.kind === "WEATHER" && alert.test(e.body)),
  );
  const outbox = entries.filter(
    (e) =>
      e.delivery &&
      !["Canceled", "Handed to radio", "Simulated"].includes(e.delivery),
  );
  const matches = reportSearch(search, (kind) => category(kind).label);
  const list = (
    tab === "Archive"
      ? entries.filter((e) => e.status === "Declined")
      : tab === "Chat"
        ? entries.filter((e) => e.kind === "CHAT" && !e.parent)
        : tab === "Outbox"
          ? outbox
          : tab === "Review"
            ? queue
            : filter === "Expired"
              ? expired
              : filter === "History"
                ? history
                : reports
  )
    .filter(
      (e) =>
        tab !== "Reports" ||
        filter === "All" ||
        filter === "Expired" ||
        filter === "History" ||
        e.status === filter,
    )
    .filter(matches);
  const navigation = useRef(0);
  const change = (t: string, preserveSearch = false) => {
    navigation.current++;
    select(undefined);
    show(t);
    if (!preserveSearch) {
      narrow("All");
      find("");
    }
    mark(false);
    warn("");
    send(false);
  };
  const pick = (r: Entry) => {
    const target = r.status === "Declined" ? "Archive" : "Reports";
    change(target, target === "Reports" && tab === target);
    select(r.id);
  };
  const request = async (path: string, payload: object, done: () => void) => {
    if (busy) return;
    hold(true);
    warn("");
    try {
      await api(path, payload);
      await refresh();
      done();
    } catch (e) {
      warn(String(e));
    } finally {
      hold(false);
    }
  };
  const update = (r: Entry, action: string, point = {}) => {
    const start = navigation.current;
    return request("entries/" + r.id, { action, ...point }, () => {
      // A late place/verify response must not dismiss a newly opened composer.
      if (start === navigation.current)
        change(action === "Declined" ? "Archive" : "Reports");
    });
  };
  const compose = tab === "New";
  const where = compose ? place : tab === "Chat" ? chatPlace : "";
  const [resolved, resolve] = useState<{
    input: string;
    point: string | null;
    note: string;
  }>();
  useEffect(() => {
    if (!where.trim()) {
      resolve(undefined);
      return;
    }
    let ignore = false;
    const t = setTimeout(
      () =>
        api("resolve", { text: where })
          .then((r) => {
            if (!ignore) resolve({ ...r, input: where });
          })
          .catch((e) => {
            if (!ignore) warn(String(e));
          }),
      120,
    );
    return () => {
      ignore = true;
      clearTimeout(t);
    };
  }, [where, data.mapHome, data.regions?.map((r) => r.revision).join()]);
  const match = resolved?.input === where ? resolved : undefined;
  const unresolved = !!where.trim() && !match?.point;
  const text = compose
    ? "#" +
      kind +
      " " +
      (match?.point || place.trim() || "NOLOC") +
      (note.trim() ? " | " + note.trim() : "")
    : chat.trim() && match?.point
      ? chat.trim() + " @ " + match.point
      : chat.trim();
  const signed = compose && signing;
  const size = new TextEncoder().encode(text).length + (signed ? 38 : 0);
  const submit = () =>
    request("messages", { text, transmit, signed }, () => {
      if (compose) {
        write("");
        locate("");
      } else {
        say("");
        locateChat("");
      }
      change(compose ? "Reports" : "Chat");
    });
  const point = (lon: number, lat: number) => {
    if (
      ![metro, ...(data.regions ?? [])].some(
        ({ bounds: [w, s, e, n] }) =>
          w <= lon && lon <= e && s <= lat && lat <= n,
      )
    ) {
      if (placing || compose) warn("Select a point within an installed map.");
      return;
    }
    if (compose) {
      locate(lat.toFixed(5) + "," + lon.toFixed(5));
      warn("");
    } else if (placing && selected) update(selected, "Place", { lon, lat });
  };
  const controls = (
    <>
      <div className="row">
        <span>{size} / 165 bytes</span>
        {data.radio && (
          <label>
            <input
              type="checkbox"
              checked={transmit}
              onChange={(e) => send(e.target.checked)}
            />{" "}
            Queue for radio
          </label>
        )}
      </div>
      <button
        className="primary wide"
        disabled={
          busy ||
          !text ||
          size > 165 ||
          !!((transmit || signed || tab === "Chat") && unresolved) ||
          (tab === "Chat" && !!chatPlace.trim() && chat.trim().startsWith("#"))
        }
        onClick={submit}
      >
        <Send size={16} />
        {transmit
          ? "Queue for channel " + data.channel
          : data.demo
            ? "Add to drill"
            : compose
              ? "Save locally"
              : "Save local message"}
      </button>
    </>
  );
  const mapRows = available.filter((r) => {
    if (r.lon == null) return false;
    if (r.kind === "SOS") return true;
    if (!shows(r, filters)) return false;
    if (
      tab !== "Reports" ||
      selected ||
      ["Expired", "History"].includes(filter)
    )
      return true;
    return (filter === "All" || filter === r.status) && matches(r);
  });
  const channelName = data.demo
    ? "demo"
    : data.testMesh
      ? "Test Mesh"
      : data.radio
        ? "channel " + data.channel
        : "local workspace";
  return (
    <>
      <header>
        <div className="brand">
          <RadioTower size={24} />
          Decentral <b>IA</b>
        </div>
        <span className="station">Desktop station</span>
        <div className="grow" />
        {data.testMesh && (
          <strong className="drill">TEST MESH · UNENCRYPTED</strong>
        )}
        {data.demo && <strong className="drill">DRILL · SIMULATED</strong>}
        <BitcoinRelay
          counts={data.bitcoin}
          channel={channelName}
          radio={data.radio}
        />
        <ReportFiles channel={channelName} refresh={refresh} />
        <Contacts
          temporary={data.demo || data.testMesh}
          radio={data.radio}
          onChange={sign}
        />
        <span className="connection">
          <Radio size={17} />
          {data.status}
          {data.radio ? " · CH " + data.channel : ""}
        </span>
        <button className="primary" onClick={() => change("New")}>
          <Plus size={17} />
          New report
        </button>
      </header>
      <section>
        <aside>
          <nav>
            {(
              [
                ["Reports", Inbox],
                ["Review", LocateFixed],
                ["Chat", MessagesSquare],
                ["Archive", Archive],
                ["Outbox", Send],
              ] as const
            ).map(([t, I]) => (
              <button
                key={t}
                title={t}
                aria-label={t}
                className={tab === t ? "chosen" : ""}
                onClick={() => change(t)}
              >
                <I size={17} />
                {t === "Archive" || t === "Outbox" ? "" : t}
                {t === "Review" && queue.length > 0 && (
                  <small>{queue.length}</small>
                )}
                {t === "Outbox" && outbox.length > 0 && (
                  <small>{outbox.length}</small>
                )}
              </button>
            ))}
          </nav>
          {error && (
            <div className="warning" role="alert">
              {error}
              <button onClick={() => warn("")}>
                <X size={15} />
              </button>
            </div>
          )}
          {compose ? (
            <div className="form">
              <button onClick={() => change("Reports")}>
                <ChevronLeft size={16} />
                Back
              </button>
              <h2>New report</h2>
              <label>
                Category
                <select value={kind} onChange={(e) => tag(e.target.value)}>
                  {Object.keys(types)
                    .filter((k) => k !== "SOS")
                    .map((k) => (
                      <option value={k} key={k}>
                        {types[k].label}
                      </option>
                    ))}
                </select>
              </label>
              <Categories list={data.categories ?? []} refresh={refresh} />
              <label>
                Location
                <input
                  value={place}
                  onChange={(e) => locate(e.target.value)}
                  placeholder="6th Ave & University Ave"
                />
              </label>
              <p>
                Click the map to place a pin, enter an intersection or leave
                blank for review.
              </p>
              <label>
                Description
                <textarea
                  value={note}
                  onChange={(e) => write(e.target.value)}
                  placeholder="What did you observe?"
                />
              </label>
              {match?.note && <p className="warning">{match.note}</p>}
              <div className="preview">{text}</div>
              <p>
                {signed
                  ? "Signing on · includes 38 bytes for the report ID."
                  : "Unsigned · unlock signing in Contacts."}
              </p>
              {controls}
            </div>
          ) : selected ? (
            <div className="form">
              <button onClick={() => change(tab, tab === "Reports")}>
                <ChevronLeft size={16} />
                Back to {tab.toLowerCase()}
              </button>
              <h2>{category(selected.kind).label}</h2>
              <span className="badge">{verdict(selected)}</span>{" "}
              <span className="badge">{selected.source}</span>
              {selected.origin === "File" && (
                <span className="badge">From file</span>
              )}
              {selected.signer && (
                <>
                  <p>
                    {selected.revoked
                      ? "Revoked key"
                      : selected.callsign ||
                        (selected.origin === "You"
                          ? "Your signature"
                          : "Unknown signer")}{" "}
                    · observed{" "}
                    {new Date(selected.observed! * 1000).toLocaleString()}
                  </p>
                  {selected.role && (
                    <p>{roleText(selected.role, "send reports")}</p>
                  )}
                  <code>{displayKey(selected.signer)}</code>
                </>
              )}
              {selected.note && <p className="warning">{selected.note}</p>}
              <h3>{selected.detail || selected.location}</h3>
              <p>
                {new Date(selected.created * 1000).toLocaleString()} ·{" "}
                {selected.origin}
              </p>
              <div className="preview">{selected.body}</div>
              <p>
                {selected.lon == null
                  ? alert.test(selected.body)
                    ? "Covers whole counties"
                    : "Location needs review"
                  : selected.lat!.toFixed(5) + ", " + selected.lon.toFixed(5)}
              </p>
              <FollowUps
                key={selected.id}
                report={selected}
                entries={entries}
                signing={signing}
                radio={data.radio}
                busy={busy}
                submit={(payload, done) => request("messages", payload, done)}
              />
              {selected.review && <p>Your note: {selected.review}</p>}
              <SharedChecks
                report={selected}
                signing={signing}
                radio={data.radio}
                busy={busy}
                share={(checked) =>
                  request(
                    "entries/" + selected.id + "/check",
                    { checked },
                    () => {},
                  )
                }
              />
              {!!selected.moved && (
                <button
                  className="outline wide"
                  onClick={() => update(selected, "Unplace")}
                >
                  <Undo2 size={16} />
                  Put back where it was received
                </button>
              )}
              {selected.kind !== "SOS" && (
                <Grouping
                  entry={selected}
                  entries={entries}
                  pick={pick}
                  save={(payload) => request("group", payload, () => {})}
                />
              )}
              {selected.kind !== "SOS" && selected.status !== "Declined" && (
                <ReportExpiry
                  entry={selected}
                  save={(payload) => request("expiry", payload, () => {})}
                />
              )}
              {selected.kind === "SOS" ? (
                <div className="warning">
                  Unverified message. This app cannot summon help.
                </div>
              ) : selected.status === "Declined" ? (
                <button
                  className="outline"
                  onClick={() => update(selected, "Pending")}
                >
                  <Undo2 size={16} />
                  Restore
                </button>
              ) : (
                <>
                  <button
                    className="outline wide"
                    onClick={() => mark(!placing)}
                  >
                    <MapPin size={16} />
                    {placing
                      ? "Click map to save · Cancel"
                      : "Set location on map"}
                  </button>
                  {selected.status === "Pending" && (
                    <input
                      key={selected.id}
                      ref={reviewNote}
                      maxLength={200}
                      aria-label="Verification note, optional"
                      placeholder="Verification note (optional)"
                    />
                  )}
                  {selected.status === "Pending" && (
                    <button
                      className="wide outline"
                      onClick={() =>
                        update(selected, "Accepted", {
                          note: reviewNote.current?.value ?? "",
                        })
                      }
                    >
                      Accept without verifying
                    </button>
                  )}
                  {selected.status === "Accepted" && (
                    <button
                      className="outline wide"
                      onClick={() => update(selected, "Pending")}
                    >
                      Back to pending
                    </button>
                  )}
                  <div className="actions">
                    <button
                      className="primary"
                      disabled={!selected.lon || selected.status === "Verified"}
                      onClick={() =>
                        update(selected, "Verified", {
                          note:
                            reviewNote.current?.value ?? selected.review ?? "",
                        })
                      }
                    >
                      <Check size={16} />
                      Verify
                    </button>
                    {selected.status === "Verified" && (
                      <button
                        className="outline"
                        onClick={() => update(selected, "Pending")}
                      >
                        <Undo2 size={16} />
                        Undo verification
                      </button>
                    )}
                    <button
                      className="outline"
                      onClick={() => update(selected, "Declined")}
                    >
                      <X size={16} />
                      Decline
                    </button>
                  </div>
                </>
              )}
            </div>
          ) : (
            <>
              <div className="heading">
                <h2>
                  {
                    {
                      Reports: "Incident feed",
                      Review: "Location review",
                      Chat: "Channel chat",
                      Archive: "Declined reports",
                      Outbox: "Outgoing queue",
                    }[tab]
                  }{" "}
                  <span>{list.length}</span>
                </h2>
                {tab === "Reports" && (
                  <>
                    <label className="search">
                      <Search size={17} />
                      <input
                        type="search"
                        aria-label="Search reports"
                        title="Find words in reports, categories, callsigns and review notes"
                        placeholder="Search reports"
                        onKeyDown={(e) => {
                          if (e.key === "Escape") find("");
                        }}
                        value={search}
                        onChange={(e) => find(e.target.value.trimStart())}
                      />
                    </label>
                    <div className="filters">
                      {[
                        "All",
                        "Pending",
                        "Accepted",
                        "Verified",
                        ...(expired.length ? ["Expired"] : []),
                        ...(history.length ? ["History"] : []),
                      ].map((f) => (
                        <button
                          key={f}
                          className={filter === f ? "selected" : ""}
                          onClick={() => narrow(f)}
                        >
                          {f === "Expired"
                            ? `Expired (${expired.length})`
                            : f === "Accepted"
                              ? "Accepted · Unverified"
                              : f === "History"
                                ? `History (${history.length})`
                                : f}
                        </button>
                      ))}
                    </div>
                    <FilterPanel
                      value={filters}
                      change={filterBy}
                      middle={() => middle.current}
                    />
                  </>
                )}
              </div>
              <div className="feed">
                {!list.length && (
                  <div className="empty">
                    <Inbox />
                    <h3>
                      {search || (tab === "Reports" && available.length)
                        ? "No matches"
                        : "No items yet"}
                    </h3>
                    {tab === "Reports" && !search && (
                      <p>
                        {filter !== "All"
                          ? "Select All to see other active reports."
                          : history.length
                            ? "Filters hide all active reports. Open History to see them."
                            : expired.length
                              ? "Open Expired to see past reports."
                              : "Add a local report to explore the map."}
                      </p>
                    )}
                  </div>
                )}
                {list.map((r) => {
                  const { icon: Icon, color, label } = category(r.kind);
                  return tab === "Chat" || tab === "Outbox" ? (
                    <article key={r.id}>
                      <b>{r.origin}</b> · {clock(r.created)}
                      <p>{r.body}</p>
                      {r.phase === 1 &&
                      !["Handed to radio", "Simulated"].includes(r.delivery)
                        ? "Signature · "
                        : ""}
                      {r.delivery}
                      {r.delivery === "Uncertain" &&
                        " · A late answer may still arrive. Retrying could send a duplicate."}
                      {["Queued", "Approved"].includes(r.delivery) &&
                        (data.status === "Radio busy"
                          ? " · radio queue full, waiting for space"
                          : data.status === "Connected"
                            ? " · waiting its turn, one message every 10 seconds"
                            : " · waiting for the radio")}
                      {tab === "Outbox" && (
                        <div className="actions">
                          {["Stale", "Uncertain", "Refused"].includes(
                            r.delivery,
                          ) && (
                            <button onClick={() => update(r, "Retry")}>
                              Confirm retry
                            </button>
                          )}
                          <button
                            disabled={r.delivery === "Sending"}
                            onClick={() => update(r, "Cancel")}
                          >
                            Cancel
                          </button>
                        </div>
                      )}
                    </article>
                  ) : (
                    <button className="item" key={r.id} onClick={() => pick(r)}>
                      <span
                        className="type"
                        style={{ color, background: color + "16" }}
                      >
                        <Icon size={20} />
                      </span>
                      <div className="summary">
                        <div className="row">
                          <b
                            style={{
                              color: r.kind === "SOS" ? color : undefined,
                            }}
                          >
                            {label}
                          </b>
                          <time>{clock(r.created)}</time>
                        </div>
                        <div className="description">
                          {(r.detail || r.location || r.body).replace(
                            alert,
                            "",
                          )}
                        </div>
                        <div className="meta">
                          <span className={"badge " + r.status}>
                            {verdict(r)}
                          </span>
                          {r.sources
                            ? "Grouped · " + sourceTotal(r.sources) + " · "
                            : ""}
                          {r.followUps &&
                            r.followUps.length +
                              " update" +
                              (r.followUps.length === 1 ? "" : "s") +
                              " · "}
                          {r.origin === "File" && "File · "}
                          {r.source}
                          {r.lon == null &&
                            !alert.test(r.body) &&
                            " · Needs location"}
                          {r.delivery && " · " + r.delivery}
                        </div>
                      </div>
                    </button>
                  );
                })}
              </div>
              {tab === "Chat" && (
                <div className="chat">
                  <textarea
                    value={chat}
                    placeholder="Write a message"
                    onChange={(e) => say(e.target.value)}
                  />
                  {chatPlace.trim() && chat.trim().startsWith("#") && (
                    <p>A location can't be added to text starting with #.</p>
                  )}
                  <input
                    value={chatPlace}
                    onChange={(e) => locateChat(e.target.value)}
                    aria-label="Location to add, optional"
                    placeholder="Add a location (optional)"
                  />
                  {controls}
                </div>
              )}
            </>
          )}
          <footer>
            <span className="led" />{" "}
            {data.testMesh
              ? data.phone
                ? "Wi-Fi " + data.phone
                : "Local simulator · resets on exit"
              : data.demo
                ? "Demo · changes reset on exit"
                : data.radio
                  ? "Private radio · channel " + data.channel
                  : "Local workspace · no radio"}
            <button
              title="Station details"
              aria-label="Station details"
              aria-haspopup="dialog"
              onClick={(event) => {
                event.currentTarget.focus();
                station.current?.showModal();
                station.current?.scrollTo(0, 0);
              }}
            >
              <ArrowUpRight size={16} />
            </button>
          </footer>
        </aside>
        <MapHistory
          coverage={data.coverage}
          weather={data.weather}
          antennas={data.antennas ?? []}
          demo={data.demo}
          connection={data.status}
          regions={data.regions ?? []}
          home={data.mapHome ?? ""}
          refresh={refresh}
          tab={tab}
          temporary={data.demo || data.testMesh}
          rows={mapRows}
          hiddenCount={
            available.filter((r) => r.lon != null).length - mapRows.length
          }
          selected={selected?.expired ? undefined : selected}
          pick={pick}
          onPoint={point}
          reviewing={placing}
          placing={placing || compose}
          center={middle}
        />
        <dialog
          ref={station}
          className="dialog"
          aria-labelledby="station-title"
        >
          <div className="stationHeading">
            <h2 id="station-title">Station details</h2>
            <button
              className="outline"
              onClick={() => station.current?.close()}
            >
              <X size={16} /> Close
            </button>
          </div>
          <ExpirySettings
            policy={data.lifetimes ?? {}}
            save={(payload) => request("expiry", payload, () => {})}
          />
          <Categories list={data.categories ?? []} refresh={refresh} />
          <Sync demo={data.demo} temporary={data.testMesh} refresh={refresh} />
          <strong>New HERE reports</strong>
          {[
            [30, 60, 120, 300],
            [50, 100, 250, 500],
          ].map((options, i) => (
            <label className="row" key={i}>
              {i ? "Accuracy within" : "Position age up to"}
              <select
                disabled={busy || !data.limits}
                value={data.limits?.[i]}
                onChange={(e) => {
                  const [seconds, meters] = data.limits!;
                  const v = Number(e.target.value);
                  void request(
                    "limits",
                    { seconds: i ? seconds : v, meters: i ? v : meters },
                    () => {},
                  );
                }}
              >
                {options.map((v) => (
                  <option key={v} value={v}>
                    {v} {i ? "m" : "seconds"}
                  </option>
                ))}
              </select>
            </label>
          ))}
          {error && <p role="alert">{error}</p>}
          <p>
            {data.status} · {reports.length} active reports
          </p>
          <p>Version {data.version}</p>
          <p>
            Built-in street map · Des Moines metro. Add others under Maps.
            <br />
            OpenStreetMap data, 23 Dec 2026 · ODbL
          </p>
          <p>
            {data.phone && (
              <>
                iPhone Radio → Wi-Fi → {data.phone}. Choose Test Mesh. Keep the
                app open. Anyone on this network can read or inject drill
                messages. Close this station to stop.
                <br />
              </>
            )}
            Start with --radio usb:PORT, ble:ADDRESS or tcp:HOST and --channel
            INDEX to use a configured private channel. Unlock Contacts to sign
            new reports. Chat stays unsigned. This build cannot summon help.
          </p>
        </dialog>
      </section>
    </>
  );
}
createRoot(document.getElementById("root")!).render(<App />);
