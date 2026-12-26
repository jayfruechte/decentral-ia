import { useId, useRef, useState } from "react";
import { X } from "lucide-react";
import { api, colors, copyText, icons, type Custom } from "./model";
import { scan } from "./Contacts";

const blank: Custom = { tag: "", icon: "pin", color: "green", name: "" };

function Row({
  category,
  children,
}: {
  category: Custom;
  children?: React.ReactNode;
}) {
  const Icon = icons[category.icon];
  return (
    <div className="categoryRow">
      <span style={{ background: colors[category.color] }}>
        <Icon size={17} />
      </span>
      <div>
        <b>{category.name}</b>
        <br />
        <small>#{category.tag}</small>
      </div>
      {children}
    </div>
  );
}

/** Categories the owner named, and the code that hands them to other people. */
export function Categories({
  list,
  refresh,
}: {
  list: Custom[];
  refresh: () => Promise<void>;
}) {
  const id = useId();
  const dialog = useRef<HTMLDialogElement>(null);
  const [draft, edit] = useState<Custom>();
  const [isNew, fresh] = useState(true);
  const [share, setShare] = useState<{ code: string; image: string }>();
  const [copied, setCopied] = useState(false);
  const [code, enter] = useState("");
  const [incoming, preview] = useState<Custom[]>();
  const [replacing, replace] = useState<string[]>([]);
  const [busy, hold] = useState(false);
  const [error, warn] = useState("");

  async function run(work: () => Promise<void>) {
    hold(true);
    warn("");
    try {
      await work();
    } catch (e) {
      warn(e instanceof Error ? e.message : String(e));
    } finally {
      hold(false);
    }
  }
  const change = (payload: object) =>
    run(async () => {
      await api("categories", payload);
      await refresh();
      edit(undefined);
      preview(undefined);
      setShare(undefined);
      enter("");
    });
  const check = (value: string) =>
    run(async () => {
      preview(undefined);
      replace([]);
      preview(await api("categories", { action: "read", code: value }));
    });
  const mine = (c: Custom) => list.find((m) => m.tag === c.tag);
  const same = (a: Custom, b: Custom) =>
    a.name === b.name && a.icon === b.icon && a.color === b.color;

  return (
    <>
      <button
        type="button"
        className="outline wide"
        onClick={() => {
          edit(undefined);
          preview(undefined);
          setShare(undefined);
          warn("");
          dialog.current?.showModal();
        }}
      >
        Your categories{list.length ? " (" + list.length + ")" : ""}
      </button>
      <dialog
        ref={dialog}
        aria-labelledby={id + "title"}
        className="dialog transfer"
      >
        <div className="stationHeading">
          <h2 id={id + "title"}>Your categories</h2>
          <button
            type="button"
            aria-label="Close your categories"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        {error && <p role="alert">{error}</p>}
        {draft ? (
          <>
            <label>
              Name
              <input
                value={draft.name}
                placeholder="Community garden"
                onChange={(e) => edit({ ...draft, name: e.target.value })}
              />
            </label>
            <label>
              Tag
              <input
                value={draft.tag}
                placeholder="GARDEN"
                disabled={!isNew}
                onChange={(e) =>
                  edit({ ...draft, tag: e.target.value.toUpperCase() })
                }
              />
            </label>
            <p>
              {isNew
                ? "The tag is what goes over the radio, so keep it short. Everyone in your group needs the same one."
                : "The tag can't change, because it's how reports are matched."}
            </p>
            <div className="choices" role="group" aria-label="Icon">
              {Object.entries(icons).map(([name, Icon]) => (
                <button
                  type="button"
                  key={name}
                  aria-label={name}
                  title={name}
                  aria-pressed={draft.icon === name}
                  onClick={() => edit({ ...draft, icon: name })}
                >
                  <Icon size={18} />
                </button>
              ))}
            </div>
            <div className="choices" role="group" aria-label="Color">
              {Object.entries(colors).map(([name, color]) => (
                <button
                  type="button"
                  key={name}
                  aria-label={name}
                  title={name}
                  aria-pressed={draft.color === name}
                  style={{ background: color }}
                  onClick={() => edit({ ...draft, color: name })}
                />
              ))}
            </div>
            <div className="row">
              <button
                type="button"
                className="primary"
                disabled={busy}
                onClick={() => void change({ action: "save", ...draft, isNew })}
              >
                Save
              </button>
              <button
                type="button"
                className="outline"
                onClick={() => {
                  edit(undefined);
                  warn("");
                }}
              >
                Cancel
              </button>
              {!isNew && (
                <button
                  type="button"
                  className="outline"
                  disabled={busy}
                  onClick={() => {
                    if (
                      confirm(
                        `Delete ${draft.name}? Its reports stay, shown as #${draft.tag}.`,
                      )
                    )
                      void change({ action: "delete", tag: draft.tag });
                  }}
                >
                  Delete
                </button>
              )}
            </div>
          </>
        ) : (
          <>
            <p>
              Name what matters to your group, like a community garden or a
              potluck. People without your category still get the report, shown
              by its tag.
            </p>
            {list.map((c) => (
              <Row category={c} key={c.tag}>
                <button
                  type="button"
                  className="outline"
                  aria-label={"Edit " + c.name}
                  onClick={() => {
                    fresh(false);
                    edit(c);
                  }}
                >
                  Edit
                </button>
              </Row>
            ))}
            <button
              type="button"
              className="primary wide"
              disabled={list.length >= 12}
              onClick={() => {
                fresh(true);
                edit(blank);
              }}
            >
              Add a category
            </button>
            {!!list.length && (
              <>
                <h3>Share with your group</h3>
                {share ? (
                  <>
                    <img src={share.image} alt="Your categories as a QR code" />
                    <textarea
                      readOnly
                      id={id + "code"}
                      rows={3}
                      aria-label="Your category code"
                      value={share.code}
                      onFocus={(e) => e.target.select()}
                    />
                    <button
                      type="button"
                      className="outline wide"
                      onClick={async () => {
                        if (await copyText(share.code, id + "code"))
                          setCopied(true);
                        else warn("Copying was blocked. Copy the code above.");
                      }}
                    >
                      {copied ? "Copied" : "Copy the code"}
                    </button>
                    <p>
                      It holds the names, tags, icons and colors above, and
                      nothing about you. It isn't sent by radio.
                    </p>
                  </>
                ) : (
                  <button
                    type="button"
                    className="outline wide"
                    disabled={busy}
                    onClick={() =>
                      void run(async () => {
                        setCopied(false);
                        setShare(await api("categories"));
                      })
                    }
                  >
                    Show the code
                  </button>
                )}
              </>
            )}
            <h3>Add from a code</h3>
            <label>
              Photo of a QR code
              <input
                type="file"
                accept="image/png,image/jpeg,image/webp"
                onChange={(e) => {
                  const file = e.target.files?.[0];
                  // Choosing the same photo again must start a fresh scan.
                  e.currentTarget.value = "";
                  if (file)
                    void run(async () => {
                      const value = await scan(file);
                      enter(value);
                      await check(value);
                    });
                }}
              />
            </label>
            <label>
              Or paste the code
              <textarea
                rows={3}
                placeholder="DIC1:…"
                value={code}
                onChange={(e) => {
                  enter(e.target.value);
                  preview(undefined);
                }}
              />
            </label>
            {incoming ? (
              <>
                {incoming.map((c) => {
                  const old = mine(c);
                  return (
                    <div key={c.tag}>
                      <Row category={c} />
                      {old && same(old, c) && <p>You already have this one.</p>}
                      {old && !same(old, c) && (
                        <label className="check">
                          <input
                            type="checkbox"
                            checked={replacing.includes(c.tag)}
                            onChange={(e) =>
                              replace(
                                e.target.checked
                                  ? [...replacing, c.tag]
                                  : replacing.filter((t) => t !== c.tag),
                              )
                            }
                          />
                          Replace yours, {old.name}
                        </label>
                      )}
                    </div>
                  );
                })}
                <p>
                  Only add codes from someone you know. The code doesn't say who
                  made it.
                </p>
                <button
                  type="button"
                  className="primary wide"
                  disabled={
                    busy ||
                    !incoming.some((c) => !mine(c) || replacing.includes(c.tag))
                  }
                  onClick={() =>
                    void change({ action: "import", code, replacing })
                  }
                >
                  Add these
                </button>
              </>
            ) : (
              <button
                type="button"
                className="outline wide"
                disabled={busy || !code.trim()}
                onClick={() => void check(code)}
              >
                Check the code
              </button>
            )}
          </>
        )}
      </dialog>
    </>
  );
}
