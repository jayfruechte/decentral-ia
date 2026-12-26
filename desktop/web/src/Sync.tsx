import { useEffect, useRef, useState } from "react";
import { X } from "lucide-react";
import { api, copyText } from "./model";

type Info = {
  on: boolean;
  address: string;
  moved: boolean;
  paired: boolean;
  synced: number | null;
  waiting: boolean;
  problem: string;
};

/** Copies the owner's reviews and private map to their own iPhone. The iPhone starts each sync. */
export function Sync({
  demo,
  temporary,
  refresh,
}: {
  demo: boolean;
  temporary: boolean;
  refresh: () => Promise<void>;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [open, show] = useState(false);
  const [info, set] = useState<Info>();
  const [code, invite] = useState<{ code: string; image: string }>();
  const [copied, setCopied] = useState(false);
  const [busy, hold] = useState(false);
  const [error, warn] = useState("");
  const last = useRef<number | null>(null);

  useEffect(() => {
    if (!open) return;
    const poll = async () => {
      try {
        const now: Info = await api("sync");
        set(now);
        if (!now.waiting) invite(undefined);
        if (now.synced !== last.current) {
          last.current = now.synced;
          window.dispatchEvent(new Event("synced"));
          await refresh();
        }
      } catch {
        warn("Station disconnected.");
      }
    };
    void poll();
    const t = setInterval(poll, 1500);
    return () => clearInterval(t);
  }, [open]);

  const act = async (action: string) => {
    hold(true);
    warn("");
    try {
      const result = await api("sync", { action });
      if (action === "invite") {
        setCopied(false);
        invite(result);
        set(await api("sync"));
      } else {
        invite(undefined);
        set(result);
      }
    } catch (e) {
      warn(e instanceof Error ? e.message : String(e));
    } finally {
      hold(false);
    }
  };

  return (
    <>
      <button
        type="button"
        className="outline wide"
        onClick={() => {
          warn("");
          show(true);
          dialog.current?.showModal();
        }}
      >
        Sync with your iPhone
      </button>
      <dialog
        ref={dialog}
        aria-labelledby="syncTitle"
        className="dialog transfer"
        onClose={() => show(false)}
      >
        <div className="stationHeading">
          <h2 id="syncTitle">Sync with your iPhone</h2>
          <button
            type="button"
            aria-label="Close sync"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        <p>
          Copies your reviews, moved pins, private notes, lines and areas
          between this computer and your own iPhone. It goes over your Wi-Fi,
          encrypted. It never goes by radio or over the internet.
        </p>
        <p>
          Keys, contacts, chat and Bitcoin transactions aren't copied. Reports
          aren't either: use Share for those.
        </p>
        {temporary && !demo && (
          <p className="warning">
            This is a drill. Anything you sync from here goes into your iPhone's
            own notes.
          </p>
        )}
        {error && <p role="alert">{error}</p>}
        {!info?.on ? (
          <button
            type="button"
            className="primary wide"
            disabled={busy || demo}
            onClick={() => void act("on")}
          >
            {demo ? "Not available in the demo" : "Turn on sync"}
          </button>
        ) : (
          <>
            <p>
              <b>Sync is on</b> at {info.address}, until you turn it off or
              close this app.
            </p>
            {info.moved && info.paired && !code && (
              <p className="warning">
                Something else on this computer uses sync's usual port. Show a
                new code and scan it on the iPhone.
              </p>
            )}
            {info.problem && <p className="warning">{info.problem}</p>}
            {info.paired && (
              <p>
                Paired with an iPhone.{" "}
                {info.synced
                  ? "Last synced " +
                    new Date(info.synced * 1000).toLocaleString() +
                    "."
                  : "Not synced yet."}{" "}
                To sync, open the Radio tab on the iPhone, then Sync with your
                desktop.
              </p>
            )}
            {code ? (
              <>
                <img src={code.image} alt="Sync pairing code" />
                <p>
                  On the iPhone, open the Radio tab, then Sync with your
                  desktop, and scan this. It works once, for 5 minutes. Don't
                  let anyone else scan it.
                </p>
                <textarea
                  readOnly
                  id="syncCode"
                  rows={3}
                  aria-label="Sync code as text"
                  value={code.code}
                  onFocus={(e) => e.target.select()}
                />
                <button
                  type="button"
                  className="outline wide"
                  onClick={async () => {
                    if (await copyText(code.code, "syncCode")) setCopied(true);
                    else warn("Copying was blocked. Copy the code above.");
                  }}
                >
                  {copied ? "Copied" : "Copy the code"}
                </button>
              </>
            ) : (
              <button
                type="button"
                className={(info.paired ? "outline" : "primary") + " wide"}
                disabled={busy}
                onClick={() => void act("invite")}
              >
                {info.paired
                  ? "Show a new code"
                  : "Show a code for your iPhone"}
              </button>
            )}
            <button
              type="button"
              className="outline wide"
              disabled={busy}
              onClick={() => void act("off")}
            >
              Turn off sync
            </button>
          </>
        )}
        {info?.paired && (
          <button
            type="button"
            className="outline wide"
            disabled={busy}
            onClick={() => {
              if (
                confirm("Unpair the iPhone? Nothing is deleted on either one.")
              )
                void act("unpair");
            }}
          >
            Unpair the iPhone
          </button>
        )}
      </dialog>
    </>
  );
}
