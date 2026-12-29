import {
  Flame,
  Construction,
  Zap,
  Waves,
  CloudLightning,
  HeartPulse,
  TriangleAlert,
  Droplet,
  House,
  Package,
  Radio,
  MapPin,
  Siren,
  type LucideIcon,
  Utensils,
  Leaf,
  TreePine,
  PawPrint,
  Wrench,
  Users,
  Building2,
  GraduationCap,
  BookOpen,
  Heart,
  Star,
  Flag,
  Eye,
  Phone,
  Bike,
  Bus,
  Trash2,
  Snowflake,
} from "lucide-react";
/** What the chosen organizer said about whoever signed this. `by` is null when that's you. */
export type Role = { by: string | null; organizer: boolean };
export type Entry = {
  role?: Role;
  target?: string;
  parent?: number;
  followUps?: { id: number; word: string; details: string }[];
  incident?: number;
  sources?: {
    mine: boolean;
    contacts: number;
    other: number;
    radios: number;
    revoked: number;
    unidentified: number;
  };
  checkedBy?: {
    contacts: string[];
    unknown: number;
    chosen?: { by: string | null; contacts: string[]; unknown: number };
  };
  shared?: { checked: boolean; state: string };
  shareable?: boolean;
  suggestions?: number[];
  keep_until?: number | null;
  expires?: number | null;
  expired?: boolean;
  trusted?: boolean;
  review?: string;
  moved?: number;
  id: number;
  kind: string;
  body: string;
  origin: string;
  detail: string;
  location: string;
  lon: number | null;
  lat: number | null;
  status: string;
  created: number;
  delivery: string;
  source: string;
  signer?: string;
  callsign?: string;
  revoked?: number;
  observed?: number;
  phase?: number;
  note: string;
};
export type State = {
  coverage?: import("./Coverage").CoverageStatus;
  weather?: import("./Weather").WeatherStatus;
  antennas?: import("./antenna").Antenna[];
  bitcoin?: { received: number; waiting: number };
  regions?: import("./Regions").Region[];
  mapHome?: string;
  version?: string;
  lifetimes?: Record<string, number>;
  categories?: Custom[];
  limits?: [number, number];
  entries: Entry[];
  status: string;
  radio: boolean;
  demo: boolean;
  testMesh: boolean;
  phone?: string;
  channel: number;
};
export const types: Record<
  string,
  { label: string; icon: LucideIcon; color: string }
> = {
  FIRE: { label: "Fire", icon: Flame, color: "#e35435" },
  ROAD: { label: "Road closure", icon: Construction, color: "#ca7614" },
  POWER: { label: "Power outage", icon: Zap, color: "#8556c6" },
  FLOOD: { label: "Flood", icon: Waves, color: "#1c73bc" },
  WEATHER: { label: "Weather", icon: CloudLightning, color: "#4565ba" },
  HAZARD: { label: "Hazard", icon: TriangleAlert, color: "#c07416" },
  WATER: { label: "Water", icon: Droplet, color: "#1288bd" },
  MEDICAL: { label: "Medical", icon: HeartPulse, color: "#d04069" },
  SHELTER: { label: "Shelter", icon: House, color: "#188863" },
  SUPPLIES: { label: "Supplies", icon: Package, color: "#945a34" },
  COMMS: { label: "Comms", icon: Radio, color: "#3e6595" },
  INFO: { label: "Information", icon: MapPin, color: "#4c606a" },
  SOS: { label: "SOS · Unverified", icon: Siren, color: "#bf2543" },
};
export const category = (kind: string) =>
  types[kind] || {
    ...types.INFO,
    label: kind.startsWith("#") ? kind : "#" + kind,
  };

/** A category the owner named. Icons and colors are in custom-categories.json. */
export type Custom = { tag: string; icon: string; color: string; name: string };
export const icons: Record<string, LucideIcon> = {
  pin: MapPin,
  food: Utensils,
  garden: Leaf,
  tree: TreePine,
  pet: PawPrint,
  tool: Wrench,
  people: Users,
  building: Building2,
  school: GraduationCap,
  book: BookOpen,
  heart: Heart,
  star: Star,
  flag: Flag,
  eye: Eye,
  phone: Phone,
  bike: Bike,
  bus: Bus,
  trash: Trash2,
  snow: Snowflake,
};
export const colors: Record<string, string> = {
  gray: "#545C66",
  green: "#2E7345",
  teal: "#15707A",
  blue: "#1C6B9E",
  purple: "#6B529E",
  pink: "#B32B5C",
  brown: "#7A4E2D",
  orange: "#A85400",
};
const builtIn = new Set(Object.keys(types));
/** Puts the owner's categories beside the built-in ones, everywhere those are listed. */
export function nameCategories(list: Custom[]) {
  for (const k of Object.keys(types)) if (!builtIn.has(k)) delete types[k];
  for (const c of list)
    types[c.tag] = {
      label: c.name,
      icon: icons[c.icon] ?? MapPin,
      color: colors[c.color] ?? colors.gray,
    };
}

/** Native windows may not offer the clipboard to a page, so fall back to copying a text box. */
export async function copyText(value: string, boxId: string) {
  try {
    await navigator.clipboard.writeText(value);
    return true;
  } catch {
    const box = document.getElementById(boxId) as HTMLTextAreaElement | null;
    box?.select();
    return !!box && document.execCommand("copy");
  }
}
export const clock = (n: number) =>
  new Date(n * 1000).toLocaleTimeString("en-US", {
    hour: "numeric",
    minute: "2-digit",
  });
export class ApiError extends Error {
  constructor(
    public status: number,
    message: string,
  ) {
    super(message);
  }
}
export async function api(path: string, data?: object) {
  const res = await fetch(
    "/api/" + path,
    data
      ? {
          method: "POST",
          headers: { "Content-Type": "application/json", "X-Decentral": "1" },
          body: JSON.stringify(data),
        }
      : {},
  );
  const json = await res.json();
  if (!res.ok) throw new ApiError(res.status, json.detail || "Request failed");
  return json;
}
