import { Undo2, Users } from "lucide-react";
import { type Entry } from "./model";

export const states: Record<string, string> = {
  Queued: "waiting to send",
  Sending: "sending",
  "Handed to radio": "sent to radio",
  Simulated: "sent to the test mesh",
  Stale: "not sent, more than 15 minutes old",
  Uncertain: "may not have been sent",
  Refused: "the radio refused it",
  "": "from your other device",
};
const failed = ["Stale", "Uncertain", "Refused"];

/** Who says they checked a report, and telling others that you did. */
export function SharedChecks({
  report,
  signing,
  radio,
  busy,
  share,
}: {
  report: Entry;
  signing: boolean;
  radio: boolean;
  busy: boolean;
  share: (checked: boolean) => void;
}) {
  const { checkedBy, shared } = report;
  const offer = radio && report.shareable;
  if (!checkedBy && !shared && !offer) return null;
  const told = shared?.checked;
  const unsure = shared && failed.includes(shared.state);
  return (
    <div role="region" className="updates" aria-label="Checked by others">
      {checkedBy && (
        <div className="update">
          <b>Others say they checked this</b>
          {checkedBy.contacts.length > 0 && (
            <p>Contacts: {checkedBy.contacts.join(", ")}</p>
          )}
          {checkedBy.unknown > 0 && (
            <p>
              {checkedBy.unknown === 1
                ? "1 key you don't know"
                : checkedBy.unknown + " keys you don't know"}
            </p>
          )}
          {checkedBy.chosen && (
            <p>
              {checkedBy.chosen.by ?? "You"} chose{" "}
              {[
                ...checkedBy.chosen.contacts,
                ...(checkedBy.chosen.unknown === 1
                  ? ["1 key you don't know"]
                  : checkedBy.chosen.unknown
                    ? [checkedBy.chosen.unknown + " keys you don't know"]
                    : []),
              ].join(", ")}{" "}
              to check reports
            </p>
          )}
          <p>This doesn't verify it on your map. Decide for yourself.</p>
        </div>
      )}
      {shared && (
        <p aria-live="polite">
          {told
            ? "You told the group you checked this"
            : "You took back that you checked this"}
          {" · " + states[shared.state]}
        </p>
      )}
      {told && report.status !== "Verified" && (
        <p className="warning">
          It's no longer verified here, but the group was told you checked it.
        </p>
      )}
      {offer && (!told || unsure) && (
        <button
          className="outline wide"
          disabled={busy || !signing}
          onClick={() => share(true)}
        >
          <Users size={16} />
          {told ? "Tell the group again" : "Tell the group you checked it"}
        </button>
      )}
      {offer && !shared && (
        <p>
          {signing
            ? "Everyone on this channel will see your key and that you checked this report. Your note and any pin you moved stay here."
            : "To tell the group you checked it, unlock your identity in Contacts."}
        </p>
      )}
      {radio && shared && (told || unsure) && (
        <button
          className="outline wide"
          disabled={busy || !signing}
          onClick={() => share(false)}
        >
          <Undo2 size={16} />
          {told ? "Take it back" : "Take it back again"}
        </button>
      )}
      {radio && shared && !offer && !signing && (
        <p>Unlock your identity in Contacts to change this.</p>
      )}
    </div>
  );
}
