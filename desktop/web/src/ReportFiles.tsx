import { useRef, useState } from "react";
import { FileUp, X } from "lucide-react";
import { api } from "./model";

type Summary = {
  channel: string;
  added: number;
  alreadyHere: number;
  skipped: number;
  signed: number;
};
export function ReportFiles({
  channel,
  refresh,
}: {
  channel: string;
  refresh: () => Promise<void>;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [hours, setHours] = useState(24);
  const [file, setFile] = useState<File>();
  const [result, setResult] = useState<Summary>();
  const [prepared, prepare] = useState<{ bytes: string; count: number }>();
  const [busy, hold] = useState(false);
  const [error, warn] = useState("");
  function reset() {
    setFile(undefined);
    setResult(undefined);
    prepare(undefined);
    warn("");
  }
  async function run(work: () => Promise<void>) {
    hold(true);
    warn("");
    try {
      await work();
    } catch (e) {
      warn(String(e));
    } finally {
      hold(false);
    }
  }
  async function read(f: File, confirm = false) {
    if (f.size > 5000000) throw Error("Maximum size is 5 MB.");
    const res = await fetch("/api/reports-file?confirm=" + confirm, {
      method: "POST",
      headers: { "X-Decentral": "1" },
      body: f,
    });
    const data = await res.json();
    if (!res.ok) throw Error(data.detail);
    setResult(data);
    setFile(confirm ? undefined : f);
    if (confirm) await refresh();
  }
  function save() {
    if (!prepared) return;
    const a = document.createElement("a");
    a.href = URL.createObjectURL(
      new Blob([prepared.bytes], { type: "application/octet-stream" }),
    );
    a.download = "Decentral IA.diareports";
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 30000);
  }
  return (
    <>
      <button
        disabled={busy}
        className="transferButton"
        aria-label="Share reports"
        title="Share reports"
        onClick={() => {
          reset();
          dialog.current?.showModal();
        }}
      >
        <FileUp size={17} />
        Share
      </button>
      <dialog
        ref={dialog}
        aria-labelledby="filesTitle"
        className="dialog transfer"
      >
        <div className="stationHeading">
          <h2 id="filesTitle">Share reports</h2>
          <button
            aria-label="Close sharing"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        <b>Export · {channel}</b>
        <p className="warning">
          Unencrypted. Anyone with the file can read the reports, locations and
          follow-ups.
        </p>
        <p>
          Excludes chat, private edits, decisions, declined reports, contacts
          and unsigned imports. Only messages with transmission IDs are
          included.
        </p>
        <div className="row">
          <select
            aria-label="Time window"
            disabled={busy}
            value={hours}
            onChange={(e) => {
              setHours(Number(e.target.value));
              prepare(undefined);
            }}
          >
            {[6, 24, 72, 168].map((h, i) => (
              <option key={h} value={h}>
                {["6 hours", "24 hours", "3 days", "7 days"][i]}
              </option>
            ))}
          </select>
          <button
            className="outline"
            disabled={busy}
            onClick={() => {
              reset();
              void run(async () => {
                const data = await api("reports-file?hours=" + hours);
                const bytes = JSON.stringify(data);
                if (new Blob([bytes]).size > 5000000)
                  throw Error("Choose a shorter time window.");
                prepare({ count: data.messages.length, bytes });
              });
            }}
          >
            Prepare file
          </button>
        </div>
        {prepared &&
          (prepared.count ? (
            <button className="primary wide" onClick={save}>
              Save {prepared.count} messages
            </button>
          ) : (
            <p>No eligible messages in this window.</p>
          ))}
        <hr />
        <label>
          Import .diareports
          <input
            type="file"
            accept=".diareports"
            disabled={busy}
            onChange={(e) => {
              const f = e.target.files?.[0];
              e.currentTarget.value = "";
              if (f) {
                reset();
                void run(() => read(f));
              }
            }}
          />
        </label>
        <p>
          Only valid signatures authenticate text. Anyone can change the channel
          label, packet numbers and times. Import into the matching workspace
          only.
        </p>
        {result && (
          <div role="status">
            <b>
              {file ? "Preview" : "Imported"} ·{" "}
              {result.channel || "Unlabeled channel"}
            </b>
            <p>
              {result.added} {file ? "new" : "added"} ({result.signed} signed) ·{" "}
              {result.alreadyHere} already here · {result.skipped} skipped
            </p>
            {file && (
              <button
                className="primary wide"
                disabled={busy}
                onClick={() => run(() => read(file, true))}
              >
                Import into {channel}
              </button>
            )}
          </div>
        )}
        {error && <p role="alert">{error}</p>}
      </dialog>
    </>
  );
}
