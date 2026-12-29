import { useState } from "react";
import { type Entry } from "./model";
import { displayKey } from "./IdentityFile";
import { roleText } from "./Roles";

export function FollowUps({
  report,
  entries,
  signing,
  radio,
  busy,
  submit,
}: {
  report: Entry;
  entries: Entry[];
  signing: boolean;
  radio: boolean;
  busy: boolean;
  submit: (payload: object, done: () => void) => void;
}) {
  const [open, toggle] = useState(false);
  const [note, write] = useState("");
  const [ended, end] = useState(false);
  const [transmit, queue] = useState(false);
  const text =
    (ended ? "Ended " : "Update ") + report.target + " | " + note.trim();
  const bytes = new TextEncoder().encode(text).length + (signing ? 38 : 0);
  const messages = new Map(entries.map((r) => [r.id, r]));
  if (!report.followUps && !report.target) return null;
  return (
    <div role="region" className="updates" aria-label="Report follow-ups">
      {report.followUps?.map((f) => {
        const e = messages.get(f.id)!;
        const author = e.revoked
          ? "Revoked key"
          : e.origin === "You"
            ? "You"
            : e.callsign || "Unknown signer";
        return (
          <div key={e.id} className="update">
            <b>{f.word === "Ended" ? "Reported ended" : "Update"}</b> ·{" "}
            {new Date(e.created * 1000).toLocaleString()}
            <p>{f.details}</p>
            <small style={{ background: "transparent", padding: 0 }}>
              {e.origin === "File" && "File · "}
              {e.signer ? author : e.source}
              {e.signer &&
                report.signer &&
                (report.signer === e.signer
                  ? " · Same signer"
                  : " · Different signer")}
              {e.delivery && " · " + e.delivery}
              {e.origin === "You" && !e.delivery && " · Local only"}
            </small>
            {e.role && <p>{roleText(e.role, "add follow-ups")}</p>}
            {e.signer && (
              <details>
                <summary>Signing key</summary>
                <code>{displayKey(e.signer)}</code>
              </details>
            )}
          </div>
        );
      })}
      {report.target &&
        (open ? (
          <form
            onSubmit={(ev) => {
              ev.preventDefault();
              submit({ text, signed: signing, transmit }, () => {
                write("");
                end(false);
                queue(false);
                toggle(false);
              });
            }}
          >
            <label>
              Follow-up type
              <select
                value={ended ? "Ended" : "Update"}
                onChange={(e) => end(e.target.value === "Ended")}
              >
                <option>Update</option>
                <option>Ended</option>
              </select>
            </label>
            <label>
              Follow-up details
              <input
                value={note}
                onChange={(e) => write(e.target.value)}
                required
              />
            </label>
            {ended && (
              <p>
                This tells others you believe it ended. The map and review
                decision stay unchanged.
              </p>
            )}
            <div className="preview">{text}</div>
            <p aria-live="polite">
              {bytes} / 165 bytes · {signing ? "App-signed" : "Unsigned"}
            </p>
            {radio && (
              <label>
                <input
                  type="checkbox"
                  checked={transmit}
                  onChange={(e) => queue(e.target.checked)}
                />{" "}
                Queue for radio
              </label>
            )}
            <div className="actions">
              <button
                type="button"
                onClick={() => {
                  queue(false);
                  toggle(false);
                }}
              >
                Cancel
              </button>
              <button
                className="primary"
                disabled={busy || !note.trim() || bytes > 165}
              >
                {transmit ? "Queue follow-up" : "Save locally"}
              </button>
            </div>
          </form>
        ) : (
          <button className="outline wide" onClick={() => toggle(true)}>
            Add follow-up
          </button>
        ))}
    </div>
  );
}
