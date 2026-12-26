"""Filter a local iPhone useful.json export to the desktop OSM street bounds."""

import json
import sys
from pathlib import Path

KINDS = {"hospital", "pharmacy", "drinking_water", "fire_station", "library"}


def metro(data):
    places = []
    for p in data["places"]:
        if p["kind"] not in KINDS:
            raise ValueError("Unknown place category")
        if -93.89 < p["lon"] < -93.38 and 41.46 < p["lat"] < 41.78:
            places.append(
                {
                    k: p[k]
                    for k in ("kind", "lat", "lon", "name", "address", "phone")
                    if k in p
                }
            )
    if not places:
        raise ValueError("No Des Moines places in the supplied file")
    return {"dataDate": data["dataDate"], "places": places}


if __name__ == "__main__":
    source = json.loads(Path(sys.argv[1]).read_text(encoding="utf8"))
    output = Path(__file__).resolve().parents[1] / "web/src/useful.json"
    output.write_text(
        json.dumps(metro(source), ensure_ascii=False, indent=2) + "\n", encoding="utf8"
    )
