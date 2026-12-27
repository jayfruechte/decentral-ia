// A path being drawn: points from taps, freehand strokes, or one circle.
// Saved as an ordinary line of at most 500 points, so older versions and sync can read it.
import { closed } from "./areas.ts";

export type Point = [number, number];
export type Shape = "points" | "freehand" | "circle";
// steps holds how many points there were after each action, so Undo takes back a whole stroke.
export type Drawing = { points: Point[]; steps: number[] };

export const MAX = 500;
const SIDES = 72;
export const empty: Drawing = { points: [], steps: [] };

export function add(d: Drawing, points: Point[]): Drawing {
  const fits = points.slice(0, MAX - d.points.length);
  if (!fits.length || closed(d.points)) return d;
  const all = [...d.points, ...fits];
  return { points: all, steps: [...d.steps, all.length] };
}

export function undo(d: Drawing): Drawing {
  const steps = d.steps.slice(0, -1);
  return { points: d.points.slice(0, steps.at(-1) ?? 0), steps };
}

// Corners placed one at a time. Dots along a stroke or a circle would hide it.
export function dots(d: Drawing): Point[] {
  return d.steps.flatMap((end, i) =>
    end - (d.steps[i - 1] ?? 0) === 1 ? [d.points[end - 1]] : [],
  );
}

// Flat, like the size of an area.
export const M = 111320;
const shrink = (lat: number) => Math.cos((lat * Math.PI) / 180);
function meters(a: Point, b: Point) {
  return Math.hypot((b[0] - a[0]) * M * shrink(a[1]), (b[1] - a[1]) * M);
}

export function circle(center: Point, edge: Point): Drawing {
  const r = meters(center, edge);
  if (r < 1) return { points: [center], steps: [1] };
  const points = Array.from({ length: SIDES }, (_, i): Point => {
    const angle = (2 * Math.PI * i) / SIDES;
    return [
      center[0] + (r * Math.sin(angle)) / (M * shrink(center[1])),
      center[1] + (r * Math.cos(angle)) / M,
    ];
  });
  points.push(points[0]);
  return { points, steps: [points.length] };
}

// Meters, or undefined when it isn't one of our circles.
export function radius(points: Point[]) {
  if (points.length !== SIDES + 1 || !closed(points)) return;
  const center: Point = [
    (points[0][0] + points[SIDES / 2][0]) / 2,
    (points[0][1] + points[SIDES / 2][1]) / 2,
  ];
  const r = meters(center, points[0]);
  return points.every((p) => Math.abs(meters(center, p) - r) < r / 100)
    ? r
    : undefined;
}

export function distance(m: number) {
  const miles = m / 1609.344;
  return miles < 0.1
    ? Math.round(miles * 5280) + " ft"
    : miles.toFixed(2) + " mi";
}

// Which points of a stroke to keep so it moves by no more than `slack` (Douglas-Peucker).
function keep(stroke: Point[], slack: number) {
  const kept = new Set([0, stroke.length - 1]);
  const spans: [number, number][] = [[0, stroke.length - 1]];
  while (spans.length) {
    const [from, to] = spans.pop()!;
    const [ax, ay] = stroke[from];
    const dx = stroke[to][0] - ax,
      dy = stroke[to][1] - ay,
      size = dx * dx + dy * dy;
    let far = slack,
      at = 0;
    for (let i = from + 1; i < to; i++) {
      const x = stroke[i][0] - ax,
        y = stroke[i][1] - ay;
      const t = size ? Math.max(0, Math.min(1, (x * dx + y * dy) / size)) : 0;
      const off = Math.hypot(x - t * dx, y - t * dy);
      if (off > far) {
        far = off;
        at = i;
      }
    }
    if (at) {
      kept.add(at);
      spans.push([from, at], [at, to]);
    }
  }
  return [...kept].sort((a, b) => a - b);
}

// Screen points in, indexes to keep out: at most `room` of them.
export function simplify(stroke: Point[], room: number, slack = 2) {
  if (stroke.length < 2 || room < 2) return [];
  let kept = keep(stroke, slack);
  while (kept.length > room) kept = keep(stroke, (slack *= 1.5));
  return kept;
}

// A stroke that comes back to where the drawing began makes an area.
export function comesBack(screen: Point[], near = 20) {
  if (screen.length < 4) return false;
  const [x, y] = screen[0],
    [ex, ey] = screen.at(-1)!;
  return (
    Math.hypot(ex - x, ey - y) <= near &&
    screen.some((p) => Math.hypot(p[0] - x, p[1] - y) > near * 2)
  );
}
