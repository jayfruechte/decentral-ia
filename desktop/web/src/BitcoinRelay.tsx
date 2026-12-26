import { useEffect, useRef, useState } from "react";
import { Bitcoin, X } from "lucide-react";
import { api } from "./model";

type Facts = {
  txid: string;
  network: number;
  parts: number;
  outputs: { amount: string; address: string | null }[];
};
type Relayed = Facts & {
  id: number;
  mine: boolean;
  sender: string;
  created: number;
  hex: string;
  states: string[];
};
type Arriving = {
  key: string;
  sender: string;
  count: number;
  have: number;
  missing: number[];
};
const networks = ["Bitcoin", "Testnet", "Signet", "Regtest"];
const moving = ["Queued", "Sending"];

function Details({ facts }: { facts: Facts }) {
  return (
    <>
      <p>
        Transaction ID
        <code className="txid">{facts.txid}</code>
      </p>
      {facts.outputs.map((o, i) => (
        <p key={i}>
          <b>{o.amount}</b>
          <code className="txid">{o.address ?? "No ordinary address"}</code>
        </p>
      ))}
      <p>
        One of these amounts is often change going back to the sender. The fee
        isn't shown, because the transaction doesn't say how much is being
        spent. Signatures and unspent coins haven't been checked.
      </p>
    </>
  );
}

export function BitcoinRelay({
  counts,
  channel,
  radio,
}: {
  counts?: { received: number; waiting: number };
  channel: string;
  radio: boolean;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [open, show] = useState(false);
  const [list, setList] = useState<{ relays: Relayed[]; arriving: Arriving[] }>();
  const [hex, type] = useState("");
  const [network, choose] = useState(0);
  const [facts, setFacts] = useState<Facts>();
  const [copied, setCopied] = useState<number>();
  const [busy, hold] = useState(false);
  const [error, warn] = useState("");

  const load = async () => setList(await api("bitcoin"));
  useEffect(() => {
    if (!open) return;
    const tick = () => void load().catch((e) => warn(String(e)));
    tick();
    const timer = setInterval(tick, 2500);
    return () => clearInterval(timer);
  }, [open]);

  async function run(work: () => Promise<unknown>) {
    hold(true);
    warn("");
    try {
      await work();
      await load();
    } catch (e) {
      warn(String(e));
    } finally {
      hold(false);
    }
  }
  function edit(text: string, on = network) {
    type(text);
    choose(on);
    setFacts(undefined);
    warn("");
  }
  const act = (r: Relayed, action: string, parts?: number[]) =>
    run(() => api("bitcoin/" + r.id, { action, parts }));
  async function copy(r: Relayed) {
    // Native windows may not offer the clipboard to a page, so fall back to copying the box.
    let done = false;
    try {
      await navigator.clipboard.writeText(r.hex);
      done = true;
    } catch {
      const box = document.getElementById(
        "raw" + r.id,
      ) as HTMLTextAreaElement | null;
      box?.select();
      done = !!box && document.execCommand("copy");
    }
    if (done) setCopied(r.id);
    else warn("Copying was blocked. Select the raw transaction and copy it.");
  }
  const title = (r: Relayed) =>
    [
      r.mine ? "Sent from here" : "From " + r.sender,
      r.network ? networks[r.network] : "",
      new Date(r.created * 1000).toLocaleString(),
    ]
      .filter(Boolean)
      .join(" · ");
  const received = list?.relays.filter((r) => !r.mine) ?? [];
  const mine = list?.relays.filter((r) => r.mine) ?? [];

  return (
    <>
      <button
        className="transferButton"
        aria-label={
          "Bitcoin transactions" +
          (counts?.received ? `, ${counts.received} received` : "")
        }
        title="Bitcoin transactions"
        onClick={() => {
          edit("");
          setCopied(undefined);
          show(true);
          dialog.current?.showModal();
        }}
      >
        <Bitcoin size={17} />
        {!!counts?.received && <small>{counts.received}</small>}
      </button>
      <dialog
        ref={dialog}
        aria-labelledby="bitcoinTitle"
        className="dialog transfer"
        onClose={() => show(false)}
      >
        <div className="stationHeading">
          <h2 id="bitcoinTitle">Bitcoin transactions</h2>
          <button
            aria-label="Close Bitcoin transactions"
            onClick={() => dialog.current?.close()}
          >
            <X />
          </button>
        </div>
        <p>
          Carries a transaction a wallet has already signed to someone with
          internet, who submits it. Until they do, nothing is paid. This isn't a
          wallet.
        </p>
        <p className="warning">
          Never paste a seed phrase or private key here.
        </p>
        {error && <p role="alert">{error}</p>}
        {!!list?.arriving.length && <h3>Arriving</h3>}
        {list?.arriving.map((a) => (
          <p key={a.key}>
            From {a.sender}: {a.have} of {a.count} parts are here. Missing part
            {a.missing.length === 1 ? "" : "s"} {a.missing.join(", ")}. Ask for{" "}
            {a.missing.length === 1 ? "it" : "them"} in chat.
          </p>
        ))}
        {!!received.length && <h3>Received, to submit</h3>}
        {received.map((r) => (
          <details key={r.id}>
            <summary>{title(r)}</summary>
            <p>
              Nothing is paid until someone submits this to the Bitcoin network.
              When you have internet, paste it into a wallet or node that can
              broadcast a raw transaction. Then tell the sender in chat, because
              their app can't know.
            </p>
            <textarea
              readOnly
              id={"raw" + r.id}
              rows={4}
              aria-label={"Raw transaction " + r.txid}
              value={r.hex}
              onFocus={(e) => e.target.select()}
            />
            <div className="row">
              <button className="primary" onClick={() => void copy(r)}>
                {copied === r.id ? "Copied" : "Copy the transaction"}
              </button>
              <button
                className="outline"
                disabled={busy}
                onClick={() => {
                  if (confirm("Delete this transaction from this computer?"))
                    void act(r, "delete");
                }}
              >
                Delete
              </button>
            </div>
            <Details facts={r} />
          </details>
        ))}
        {!!mine.length && <h3>Sent from here</h3>}
        {mine.map((r) => (
          <details key={r.id}>
            <summary>
              {title(r)} ·{" "}
              {r.states.filter((s) => s === "Handed to radio" || s === "Simulated").length}{" "}
              of {r.parts} parts sent
            </summary>
            <p>
              “Handed to radio” doesn't mean anyone received it, and nothing is
              paid until someone submits it. If someone says a part is missing,
              send that part again.
            </p>
            {r.states.map((s, i) => (
              <div className="row" key={i}>
                <span>
                  Part {i + 1}: {s === "Stale" ? "Waited too long, not sent" : s}
                </span>
                <button
                  className="outline"
                  disabled={busy || !radio || moving.includes(s)}
                  aria-label={`Send part ${i + 1} again`}
                  onClick={() => void act(r, "send", [i])}
                >
                  Send again
                </button>
              </div>
            ))}
            <div className="row">
              {r.states.some((s) => s === "Queued" || s === "Stale") ? (
                <button
                  className="outline"
                  disabled={busy}
                  onClick={() => void act(r, "cancel")}
                >
                  Cancel what's waiting
                </button>
              ) : (
                <button
                  className="outline"
                  disabled={busy || !radio}
                  onClick={() => void act(r, "send")}
                >
                  Send all of it again
                </button>
              )}
              <button
                className="outline"
                disabled={busy || r.states.includes("Sending")}
                onClick={() => {
                  if (
                    confirm(
                      "Delete this from the list? Parts already sent can't be taken back.",
                    )
                  )
                    void act(r, "delete");
                }}
              >
                Delete
              </button>
            </div>
            <Details facts={r} />
          </details>
        ))}
        <hr />
        <h3>Send a signed transaction</h3>
        <label>
          Signed transaction, as hex
          <textarea
            rows={4}
            spellCheck={false}
            autoComplete="off"
            maxLength={20000}
            value={hex}
            disabled={busy}
            onChange={(e) => edit(e.target.value)}
          />
        </label>
        <div className="row">
          <select
            aria-label="Network"
            value={network}
            disabled={busy}
            onChange={(e) => edit(hex, Number(e.target.value))}
          >
            {networks.map((n, i) => (
              <option key={n} value={i}>
                {n}
              </option>
            ))}
          </select>
          <button
            className="outline"
            disabled={busy || !hex.trim()}
            onClick={() =>
              void run(async () =>
                setFacts(await api("bitcoin", { hex, network })),
              )
            }
          >
            Check it
          </button>
        </div>
        {facts && (
          <div role="status">
            <Details facts={facts} />
            <p className="warning">
              {radio
                ? `Sends ${facts.parts} radio message${facts.parts === 1 ? "" : "s"} on ${channel}, after any reports and chat. Everyone on it can see this transaction, submit it, and tell it came from your radio. You can't take it back.`
                : "Connect a radio to send this."}
            </p>
            <button
              className="primary wide"
              disabled={busy || !radio}
              onClick={() =>
                void run(async () => {
                  await api("bitcoin", { hex, network, confirm: facts.txid });
                  edit("");
                })
              }
            >
              Send by radio
            </button>
          </div>
        )}
      </dialog>
    </>
  );
}
