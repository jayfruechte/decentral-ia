import { useEffect, useState, useRef } from "react";
import { X, LockKeyhole, ContactRound } from "lucide-react";
import { api } from "./model";

type Person = { name: string; pk: string; revoked?: number };
type Identity = Partial<Person> & {
  contacts: Person[];
  image?: string;
  code?: string;
  unlocked: boolean;
};
import { displayKey, IdentityFile } from "./IdentityFile";
import { Roles } from "./Roles";
export { displayKey };
export async function scan(file: File) {
  if (file.size > 8000000) throw Error("Choose a smaller QR image.");
  const url = URL.createObjectURL(file);
  try {
    const img = new Image();
    img.src = url;
    await img.decode();
    const canvas = document.createElement("canvas");
    const scale = Math.min(1, 1600 / Math.max(img.width, img.height));
    canvas.width = img.width * scale;
    canvas.height = img.height * scale;
    const ctx = canvas.getContext("2d")!;
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
    const { default: decode } = await import("jsqr");
    const result = decode(
      ctx.getImageData(0, 0, canvas.width, canvas.height).data,
      canvas.width,
      canvas.height,
    );
    if (!result) throw Error("No QR detected. Try a clear, cropped image.");
    return result.data;
  } finally {
    URL.revokeObjectURL(url);
  }
}

export function Contacts({
  temporary,
  radio,
  onChange,
}: {
  temporary: boolean;
  radio: boolean;
  onChange: (active: boolean) => void;
}) {
  const [mode, fileMode] = useState<"export" | "restore">();
  const ref = useRef<HTMLDialogElement>(null);
  const [info, set] = useState<Identity>({ contacts: [], unlocked: false });
  const [error, warn] = useState(""),
    [name, setName] = useState(""),
    [password, pass] = useState(""),
    [code, edit] = useState("");
  const [replacing, replace] = useState(false),
    [confirmation, confirmText] = useState("");
  const [preview, show] = useState<Person>(),
    [open, setOpen] = useState(false);
  async function act(action: string, extra: object = {}) {
    try {
      warn("");
      const result = await api("contacts", { action, ...extra });
      if (action === "preview") {
        show(result);
        return;
      }
      set(result);
      onChange(result.unlocked);
      if (action === "list") return;
      replace(false);
      confirmText("");
      pass("");
      edit("");
      show(undefined);
    } catch (e) {
      warn(String(e));
      pass("");
      show(undefined);
    }
  }
  useEffect(() => {
    void act("list");
  }, []);
  return (
    <>
      <button
        className="contactToggle"
        onClick={() => {
          void act("list").then(() => {
            ref.current?.showModal();
            setOpen(true);
          });
        }}
      >
        <ContactRound size={17} />
        Contacts {info.unlocked ? "· On" : ""}
      </button>
      <dialog
        className="contacts"
        ref={ref}
        onClose={() => {
          setOpen(false);
          fileMode(undefined);
          replace(false);
          confirmText("");
          pass("");
          edit("");
          warn("");
          show(undefined);
        }}
      >
        <div className="row">
          <h2>Identity & contacts</h2>
          <button
            className="outline"
            aria-label="Close contacts"
            onClick={() => ref.current?.close()}
          >
            <X size={17} />
          </button>
        </div>
        {temporary && (
          <p className="warning">
            Drill only. Keys and contacts disappear when this station closes.
          </p>
        )}
        {mode ? (
          <IdentityFile
            mode={mode}
            current={info.pk}
            back={() => {
              fileMode(undefined);
              void act("list");
            }}
          />
        ) : (
          <>
            {!temporary && (
              <div className="actions">
                {info.pk && (
                  <button
                    className="outline"
                    onClick={() => {
                      pass("");
                      fileMode("export");
                    }}
                  >
                    Back up identity
                  </button>
                )}
                {!info.unlocked && (
                  <button
                    className="outline"
                    onClick={() => {
                      pass("");
                      fileMode("restore");
                    }}
                  >
                    Restore from file
                  </button>
                )}
              </div>
            )}
            <div className="contactGrid">
              <div>
                <h3>{info.name || "Create a signing identity"}</h3>
                {info.pk && (
                  <>
                    <img
                      width="220"
                      alt="Your signed contact QR"
                      src={info.image}
                    />
                    <code>{displayKey(info.pk)}</code>
                    <details>
                      <summary>Copy contact text</summary>
                      <textarea
                        readOnly
                        onFocus={(e) => e.target.select()}
                        value={info.code}
                      />
                    </details>
                  </>
                )}
                {info.unlocked ? (
                  <button className="outline" onClick={() => act("lock")}>
                    <LockKeyhole size={15} />
                    Lock signing
                  </button>
                ) : (
                  <form
                    onSubmit={(e) => {
                      e.preventDefault();
                      if (replacing)
                        void act("replace", {
                          name,
                          password,
                          pk: info.pk,
                          code: confirmation,
                        });
                      else
                        void act(info.pk ? "unlock" : "create", {
                          name,
                          password,
                        });
                    }}
                  >
                    {replacing && (
                      <>
                        <p className="warning">
                          This permanently replaces your signing key, revokes it
                          locally and cancels unsent reports signed with it. Ask
                          peers to revoke the old key and scan your new QR.
                          Rotate any exposed channel key.
                        </p>
                        <input
                          required
                          pattern="REPLACE"
                          placeholder="Type REPLACE to confirm"
                          value={confirmation}
                          onChange={(e) => confirmText(e.target.value)}
                        />
                      </>
                    )}
                    {(!info.pk || replacing) && (
                      <>
                        <p>
                          Use a separate passphrase. There is no recovery if you
                          forget it.
                        </p>
                        <input
                          required
                          placeholder="Callsign"
                          aria-describedby="callsign-help"
                          pattern="[A-Za-z0-9][A-Za-z0-9_\-]{0,23}"
                          value={name}
                          onChange={(e) => setName(e.target.value)}
                        />
                        <small id="callsign-help">
                          Start with A–Z, a–z or 0–9. Underscores and hyphens
                          are also allowed after the first character. 24 max.
                        </small>
                      </>
                    )}
                    <input
                      required
                      type="password"
                      autoComplete="off"
                      placeholder="Passphrase · 12+ characters"
                      minLength={12}
                      value={password}
                      onChange={(e) => pass(e.target.value)}
                    />
                    <button className="primary">
                      {replacing
                        ? "Replace permanently"
                        : info.pk
                          ? "Unlock signing"
                          : "Create identity"}
                    </button>
                    {info.pk && (
                      <button
                        type="button"
                        className="outline"
                        onClick={() => {
                          pass("");
                          setName(info.name || "");
                          confirmText("");
                          replace(!replacing);
                        }}
                      >
                        {replacing ? "Cancel replacement" : "Replace lost key"}
                      </button>
                    )}
                  </form>
                )}
              </div>
              <div>
                <h3>Add a signed contact</h3>
                <p>
                  Choose a QR photo or paste contact text. Compare the entire
                  public key with its owner before confirming.
                </p>
                <input
                  type="file"
                  aria-label="Contact QR image"
                  accept="image/png,image/jpeg,image/webp"
                  onChange={async (e) => {
                    const f = e.target.files?.[0];
                    if (!f) return;
                    // Selecting the same photo again must start a fresh scan.
                    e.currentTarget.value = "";
                    show(undefined);
                    edit("");
                    try {
                      const value = await scan(f);
                      edit(value);
                      await act("preview", { code: value });
                    } catch (err) {
                      warn(String(err));
                    }
                  }}
                />
                <textarea
                  placeholder="DIA1:…"
                  value={code}
                  onChange={(e) => {
                    edit(e.target.value.trim());
                    show(undefined);
                  }}
                />
                {preview ? (
                  <>
                    <b>{preview.name} · Valid signature</b>
                    <code>{displayKey(preview.pk)}</code>
                    <button
                      className="primary"
                      onClick={() => act("confirm", { pk: preview.pk, code })}
                    >
                      Confirm contact
                    </button>
                  </>
                ) : (
                  <button
                    className="outline"
                    disabled={!code}
                    onClick={() => act("preview", { code })}
                  >
                    Check signature
                  </button>
                )}
                <h3>Contacts · {info.contacts.length}</h3>
                {info.contacts.map((c) => (
                  <div key={c.pk}>
                    <strong>{c.name}</strong>
                    <code>{displayKey(c.pk)}</code>
                    {c.revoked ? (
                      "Revoked"
                    ) : (
                      <button
                        className="outline"
                        onClick={() => {
                          if (
                            confirm(
                              "Permanently revoke this key in this workspace?",
                            )
                          )
                            void act("revoke", { pk: c.pk });
                        }}
                      >
                        Revoke key
                      </button>
                    )}
                  </div>
                ))}
                {open && (
                  <Roles
                    me={info.pk}
                    contacts={info.contacts}
                    unlocked={info.unlocked}
                    radio={radio}
                  />
                )}
              </div>
            </div>
            {error && (
              <p role="alert" className="warning">
                {error}
              </p>
            )}
          </>
        )}
      </dialog>
    </>
  );
}
