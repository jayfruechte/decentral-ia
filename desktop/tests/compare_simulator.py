"""Read-only comparison on a Mac with the iPhone simulator and --test-mesh running."""

import argparse
import json
import sqlite3
from pathlib import Path
from urllib.request import urlopen


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("database", type=Path, help="Simulator reports.sqlite")
    parser.add_argument("--port", type=int, default=8172)
    args = parser.parse_args()
    state = json.loads(
        urlopen(f"http://127.0.0.1:{args.port}/api/state", timeout=3).read()
    )
    if not state["testMesh"] or state["status"] != "Connected":
        raise SystemExit("Start the desktop with --test-mesh and connect the simulator")
    rows = state["entries"]
    phone = sqlite3.connect(args.database.resolve().as_uri() + "?mode=ro", uri=True)
    checked = 0
    for entry in rows:
        if entry["origin"] != "Mesh":
            continue
        sender, packet = map(int, entry["packet"].split("/"))
        expected = phone.execute(
            """select m.text, r.tag,r.latitude,r.longitude,r.details, m.radio_signed
             from messages m left join reports r using(from_node,packet)
             where m.from_node=? and m.packet=?""",
            (sender, packet),
        ).fetchone()
        if not expected:
            raise SystemExit(f"Missing on iPhone: desktop entry {entry['id']}")
        body, tag, lat, lon, details, signed = expected
        if (body, tag is None, lat, lon, details, signed) != (
            entry["body"],
            entry["kind"] == "CHAT",
            entry["lat"],
            entry["lon"],
            entry["detail"] if tag else None,
            entry["source"] == "Radio-signed",
        ):
            raise SystemExit(f"Different interpretation: desktop entry {entry['id']}")
        if tag and tag.upper() != body.split()[0][1:].rstrip(",:").upper():
            raise SystemExit(f"Different tag: desktop entry {entry['id']}")
        checked += 1
    if not checked:
        raise SystemExit("No shared test transmissions found")
    print(f"{checked} matching transmissions on desktop and iPhone simulator")


if __name__ == "__main__":
    main()
