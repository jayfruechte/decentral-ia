import type { Point } from "./drawing.ts";

export type Item = {
  kind: "note" | "line";
  title: string;
  /** Millionths of a degree, latitude first. */
  points: [number, number][];
};
export type Layer = {
  pk: string;
  layer: string;
  revision: number;
  name: string;
  items: Item[];
  signer: string | null;
  revoked: boolean;
  mine: boolean;
  hidden?: boolean;
};
export type Opened = Layer & {
  state: "new" | "update" | "same" | "older" | "differs" | "yours";
  saved?: boolean;
};

export const place = ([lat, lon]: [number, number]): Point => [
  lon / 1e6,
  lat / 1e6,
];

const closed = (i: Item) =>
  i.points.length >= 4 && String(i.points[0]) === String(i.points.at(-1));

export const kind = (i: Item) =>
  i.kind === "note" ? "Note" : closed(i) ? "Area" : "Line";

/** "2 notes, 1 line". */
export function contents(items: Item[]) {
  return ["Note", "Line", "Area"]
    .map((k) => {
      const n = items.filter((i) => kind(i) === k).length;
      return n && `${n} ${k.toLowerCase()}${n === 1 ? "" : "s"}`;
    })
    .filter(Boolean)
    .join(", ");
}

/** Never a name the file claims: only the reader's own contacts. */
export function maker(l: Pick<Layer, "signer" | "revoked" | "pk" | "mine">) {
  if (l.mine) return "Signed with your key";
  const key = l.pk.slice(0, 16).replace(/(.{4})(?=.)/g, "$1 ");
  if (l.revoked)
    return `Signed with a key you revoked${l.signer ? " · " + l.signer : ""}`;
  return l.signer
    ? "From " + l.signer
    : `From someone not in Contacts · ${key}`;
}

export function verdict(o: Opened) {
  return {
    new: "",
    update: "Newer than the one you have. Adding it replaces yours.",
    same: "You already have this one.",
    older: "You already have a newer one, so there's nothing to add.",
    differs:
      "You have this layer from the same moment, but it's different. Replace yours only if you know why.",
    yours: "This is a layer you made.",
  }[o.state];
}
