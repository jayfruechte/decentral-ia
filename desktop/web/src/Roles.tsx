import { useEffect, useState } from "react";
import { api, type Role } from "./model";
import { displayKey } from "./IdentityFile";
import { states } from "./SharedChecks";

type Member = {
  member: string;
  rights: number;
  time: number;
  state: string;
  name: string | null;
  revoked: number;
  unsure: boolean;
};
type Info = { channel: boolean; organizer: string | null; members: Member[] };
type Person = { name: string; pk: string; revoked?: number };

const kinds: [number, string][] = [
  [1, "Sends reports"],
  [2, "Adds follow-ups"],
  [4, "Checks reports"],
];
const list = (rights: number) =>
  kinds
    .filter(([bit]) => rights & bit)
    .map(([, label]) => label)
    .join(", ");

/** "Ann chose them to send reports", beside a signed report or follow-up. */
export function roleText(role: Role | undefined, doing: string) {
  if (!role) return "";
  if (role.organizer) return role.by ? "The group's organizer" : "";
  return `${role.by ?? "You"} chose them to ${doing}`;
}

/** Who organizes this channel's group and, when it's you, what each contact does. */
export function Roles({
  me,
  contacts,
  unlocked,
  radio,
}: {
  me?: string;
  contacts: Person[];
  unlocked: boolean;
  radio: boolean;
}) {
  const [info, set] = useState<Info>();
  const [error, warn] = useState("");
  const [editing, edit] = useState<string>();
  const [rights, choose] = useState(0);
  const [busy, wait] = useState(false);
  useEffect(() => {
    let live = true;
    const load = () =>
      api("roles")
        .then((i) => live && set(i))
        .catch((e) => live && warn(String(e)));
    void load();
    const timer = setInterval(load, 3000);
    return () => {
      live = false;
      clearInterval(timer);
    };
  }, [me]);
  async function send(path: string, body: object) {
    wait(true);
    warn("");
    try {
      set(await api(path, body));
      edit(undefined);
    } catch (e) {
      warn(String(e));
    } finally {
      wait(false);
    }
  }
  if (!info) return error ? <p role="alert">{error}</p> : null;
  const active = contacts.filter((c) => !c.revoked);
  const mine = !!me && info.organizer === me;
  const lost =
    !!info.organizer && !mine && !active.some((c) => c.pk === info.organizer);
  const given = new Map(info.members.map((m) => [m.member, m]));
  // Someone you gave a role and then revoked stays listed, so you can see it.
  const people: Person[] = mine
    ? [
        ...active,
        ...info.members
          .filter((m) => !active.some((c) => c.pk === m.member))
          .map((m) => ({
            pk: m.member,
            name: m.name ?? "Unknown key",
            revoked: m.revoked,
          })),
      ]
    : info.members
        .filter((m) => m.rights)
        .map((m) => ({
          pk: m.member,
          name: m.member === me ? "You" : (m.name ?? "Unknown key"),
          revoked: m.revoked,
        }));
  return (
    <div role="region" className="roles" aria-label="Group roles">
      <h3>Group roles</h3>
      <p>
        An organizer says who sends reports, adds follow-ups or checks reports.
        You'll see it beside what those people sign.
      </p>
      <label>
        Organizer of this channel
        <select
          value={info.organizer ?? ""}
          disabled={busy}
          onChange={(e) =>
            void send("roles/organizer", { pk: e.target.value || null })
          }
        >
          <option value="">Nobody</option>
          {me && <option value={me}>Me</option>}
          {active
            .filter((c) => c.pk !== me)
            .map((c) => (
              <option key={c.pk} value={c.pk}>
                {c.name}
              </option>
            ))}
          {lost && <option value={info.organizer!}>A revoked key</option>}
        </select>
      </label>
      {lost && (
        <p className="warning">
          You revoked this organizer's key, so none of their roles show.
        </p>
      )}
      {mine && (
        <p className="warning">
          Roles are labels, not locks. Anyone with the channel key can still
          read and send everything. To remove someone, change the channel key.
          People see your roles only if they have you as a contact and chose
          you.
        </p>
      )}
      {mine && !radio && <p>Connect a radio to give roles.</p>}
      {mine && radio && !info.channel && (
        <p>Waiting for the radio's private channel.</p>
      )}
      {mine && !unlocked && <p>Unlock signing to give roles.</p>}
      {mine && !people.length && <p>Add a contact first.</p>}
      {info.organizer && !mine && !lost && !people.length && (
        <p>Nothing heard from them yet. Ask them to send the roles again.</p>
      )}
      {people.map((c) => {
        const m = given.get(c.pk);
        const can =
          mine && radio && unlocked && info.channel && !c.revoked && !busy;
        return (
          <div key={c.pk} className="member">
            <strong>{c.name}</strong>
            {c.name === "Unknown key" && <code>{displayKey(c.pk)}</code>}
            <p>
              {c.revoked
                ? "Revoked key, so this role doesn't show"
                : m?.rights
                  ? list(m.rights)
                  : m
                    ? "Role taken back"
                    : "No role"}
              {mine && m && " · " + (states[m.state] ?? m.state.toLowerCase())}
            </p>
            {mine &&
              !c.revoked &&
              (editing === c.pk ? (
                <form
                  onSubmit={(e) => {
                    e.preventDefault();
                    void send("roles", { member: c.pk, rights });
                  }}
                >
                  {kinds.map(([bit, label]) => (
                    <label className="check" key={bit}>
                      <input
                        type="checkbox"
                        checked={!!(rights & bit)}
                        onChange={() => choose(rights ^ bit)}
                      />
                      {label}
                    </label>
                  ))}
                  <p>
                    Everyone on the channel can see your key, theirs and this
                    role.
                  </p>
                  <div className="actions">
                    <button
                      className="primary"
                      disabled={!can || (!rights && !m)}
                    >
                      {rights || !m?.rights ? "Send to the group" : "Take back"}
                    </button>
                    <button
                      type="button"
                      className="outline"
                      onClick={() => edit(undefined)}
                    >
                      Cancel
                    </button>
                  </div>
                </form>
              ) : (
                <div className="actions">
                  <button
                    className="outline"
                    disabled={!can}
                    onClick={() => {
                      choose(m?.rights ?? 0);
                      edit(c.pk);
                    }}
                  >
                    {m?.rights ? "Change" : "Give a role"}
                  </button>
                  {m && m.state !== "Queued" && m.state !== "Sending" && (
                    <button
                      className="outline"
                      disabled={!can}
                      onClick={() =>
                        void send("roles", { member: c.pk, rights: m.rights })
                      }
                    >
                      Send again
                    </button>
                  )}
                </div>
              ))}
          </div>
        );
      })}
      {mine && info.members.length > 0 && (
        <p>
          Nobody confirms getting a role. Send again when someone joins or was
          out of range.
        </p>
      )}
      {error && (
        <p role="alert" className="warning">
          {error}
        </p>
      )}
    </div>
  );
}
