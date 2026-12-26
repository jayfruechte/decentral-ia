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
} from "lucide-react";
export type Entry = {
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
  bitcoin?: { received: number; waiting: number };
  regions?: import("./Regions").Region[];
  mapHome?: string;
  lifetimes?: Record<string, number>;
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
  types[kind] || { ...types.INFO, label: kind };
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
