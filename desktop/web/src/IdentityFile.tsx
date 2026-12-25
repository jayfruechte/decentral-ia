import { useState } from "react";
import { api } from "./model";

type Person = { name: string; pk: string };
export const displayKey = (key: string) => key.match(/.{1,4}/g)?.join(" ");

export function IdentityFile({
  mode,
  current,
  back,
}: {
  mode: "export" | "restore";
  current?: string;
  back: () => void;
}) {
  const writing = mode === "export";
  const [file, choose] = useState<File>(),
    [preview, review] = useState<Person>(),
    [busy, wait] = useState(false),
    [error, warn] = useState(""),
    [download, ready] = useState("");
  const [secret, enter] = useState("");
  const submit = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    if (busy) return;
    wait(true);
    warn("");
    const form = e.currentTarget;
    const fields = new FormData(form);
    try {
      const password = String(fields.get("password") || "");
      if (writing && fields.get("again") !== secret)
        throw Error("Backup passphrases do not match.");
      if (preview && fields.get("again") !== password)
        throw Error("Station passphrases do not match.");
      if (!writing && (!file || file.size < 89 || file.size > 112))
        throw Error("Select a valid Decentral IA identity file.");
      const result = await api("identity-file", {
        action: writing ? "export" : preview ? "restore" : "inspect",
        current,
        file: file
          ? btoa(
              String.fromCharCode(...new Uint8Array(await file.arrayBuffer())),
            )
          : "",
        password,
        backup_password: secret,
        expected: preview?.pk,
        confirmation: fields.get("confirm") || "",
      });
      if (writing) {
        enter("");
        ready(result.file);
      } else if (!preview) review(result);
      else back();
    } catch (err) {
      warn(String(err));
    } finally {
      wait(false);
    }
  };
  function save() {
    const data = Uint8Array.from(atob(download), (v) => v.charCodeAt(0));
    const a = document.createElement("a");
    a.href = URL.createObjectURL(
      new Blob([data], { type: "application/octet-stream" }),
    );
    a.download = "Decentral IA identity.diakey";
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 60000);
  }
  return (
    <div className="identityFile">
      <h3>
        {writing ? "Back up signing identity" : "Restore signing identity"}
      </h3>
      <p>
        Only your signing key and callsign are included. Anyone with the file
        and its passphrase can sign as you. Forgotten passphrases cannot be
        recovered.
      </p>
      {download ? (
        <>
          <p>Encrypted file ready. Keep the passphrase separately.</p>
          <button className="primary" onClick={save}>
            Save .diakey file
          </button>
        </>
      ) : (
        <form autoComplete="off" onChange={() => warn("")} onSubmit={submit}>
          <fieldset disabled={busy}>
            {writing && (
              <input
                required
                name="password"
                type="password"
                placeholder="Current station passphrase"
              />
            )}
            {!writing && !preview && (
              <input
                type="file"
                aria-label="Identity file"
                required
                onChange={(e) => choose(e.target.files?.[0])}
              />
            )}
            {!preview && (
              <input
                required
                type="password"
                value={secret}
                onChange={(e) => enter(e.target.value)}
                placeholder={
                  writing
                    ? "New backup passphrase · 12+ characters"
                    : "Backup passphrase"
                }
              />
            )}
            {preview && (
              <>
                <b>{preview.name}</b>
                <code>{displayKey(preview.pk)}</code>
                <p>
                  Check the entire key.{" "}
                  {current
                    ? "This permanently retires your previous key here and cancels its pending sends. "
                    : ""}
                  Restoring will not change other devices. If a device was lost,
                  replace its key instead.
                </p>
                <input
                  required
                  type="password"
                  name="password"
                  placeholder="New station passphrase · 12+ characters"
                />
              </>
            )}
            {(writing || preview) && (
              <input
                required
                type="password"
                name="again"
                placeholder={
                  writing
                    ? "Repeat backup passphrase"
                    : "Repeat station passphrase"
                }
              />
            )}
            {preview && (
              <input
                required
                name="confirm"
                placeholder="Type RESTORE to confirm"
                pattern="RESTORE"
              />
            )}
            <button className="primary">
              {busy
                ? "Working…"
                : writing
                  ? "Encrypt backup"
                  : preview
                    ? "Restore identity"
                    : "Review identity"}
            </button>
          </fieldset>
        </form>
      )}
      {error && <p role="alert">{error}</p>}
      <button disabled={busy} className="outline" onClick={back}>
        Back to contacts
      </button>
    </div>
  );
}
