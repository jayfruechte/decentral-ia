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
export const displayKey = (key: string) => key.match(/.{1,8}/g)?.join(" ");
async function scan(file: File) {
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
  onChange,
}: {
  temporary: boolean;
  onChange: (active: boolean) => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  const [info, set] = useState<Identity>({ contacts: [], unlocked: false });
  const [error, warn] = useState(""),
    [name, setName] = useState(""),
    [password, pass] = useState(""),
    [code, edit] = useState("");
  const [preview, show] = useState<Person>();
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
          void act("list").then(() => ref.current?.showModal());
        }}
      >
        <ContactRound size={17} />
        Contacts {info.unlocked ? "· On" : ""}
      </button>
      <dialog
        className="contacts"
        ref={ref}
        onClose={() => {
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
                  void act(info.pk ? "unlock" : "create", { name, password });
                }}
              >
                {!info.pk && (
                  <>
                    <p>
                      Use a separate passphrase. There is no recovery if you
                      forget it.
                    </p>
                    <input
                      required
                      placeholder="Callsign"
                      value={name}
                      onChange={(e) => setName(e.target.value)}
                    />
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
                  {info.pk ? "Unlock signing" : "Create identity"}
                </button>
              </form>
            )}
          </div>
          <div>
            <h3>Add a signed contact</h3>
            <p>
              Choose a QR photo or paste contact text. Compare the entire public
              key with its owner before confirming.
            </p>
            <input
              type="file"
              aria-label="Contact QR image"
              accept="image/png,image/jpeg,image/webp"
              onChange={async (e) => {
                const f = e.target.files?.[0];
                if (!f) return;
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
          </div>
        </div>
        {error && (
          <p role="alert" className="warning">
            {error}
          </p>
        )}
      </dialog>
    </>
  );
}
