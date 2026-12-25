type Point = [number, number];

export function closed(p: Point[]) {
  return p.length >= 4 && p[0][0] === p.at(-1)![0] && p[0][1] === p.at(-1)![1];
}

export function geometry(points: Point[]) {
  return closed(points)
    ? { type: "Polygon" as const, coordinates: [points] }
    : { type: "LineString" as const, coordinates: points };
}

// Use the same local projection and crossing rule as the iPhone ruler.
function turn(a: Point, b: Point, c: Point) {
  return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]);
}

function inside(p: Point[], x: number, y: number) {
  let hit = false;
  for (let i = 1; i < p.length; i++) {
    const [ax, ay] = p[i - 1],
      [bx, by] = p[i];
    if (ay > y !== by > y && x < ax + ((y - ay) * (bx - ax)) / (by - ay))
      hit = !hit;
  }
  return hit;
}

export function areaLabel(
  p: Point[],
  reports?: { lon: number | null; lat: number | null }[],
) {
  if (!closed(p)) return "";
  let twice = 0;
  for (let i = 1; i < p.length; i++) {
    const a = p[i - 1],
      b = p[i];
    twice += turn(p[0], a, b);
    for (let j = i + 2; j < p.length; j++) {
      const c = p[j - 1],
        d = p[j];
      if (
        turn(a, b, c) * turn(a, b, d) < 0 &&
        turn(c, d, a) * turn(c, d, b) < 0
      )
        return "Sides cross · size and count unavailable";
    }
  }
  if (!twice) return "No enclosed area";
  const acres =
    (Math.abs(twice) * 111320 ** 2 * Math.cos((p[0][1] * Math.PI) / 180)) /
    (2 * 4046.856);
  const size =
    acres < 640
      ? acres.toFixed(acres < 10 ? 1 : 0) + " acres"
      : (acres / 640).toFixed(1) + " sq mi";
  if (!reports) return size;
  const count = reports.filter(
    (r) => r.lon != null && r.lat != null && inside(p, r.lon, r.lat),
  ).length;
  return (
    size + " · " + count + (count === 1 ? " report" : " reports") + " inside"
  );
}
