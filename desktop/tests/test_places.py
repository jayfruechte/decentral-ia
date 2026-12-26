import json
from pathlib import Path

from scripts.import_places import KINDS, metro


def test_bundled_places():
    root = Path(__file__).resolve().parents[1]
    data = json.loads((root / "web/src/useful.json").read_text(encoding="utf8"))
    assert metro(data) == data
    assert {p["kind"] for p in data["places"]} == KINDS
    original = data["places"][0]
    data["places"].append(original | {"lon": -94})
    assert len(metro(data)["places"]) == len(data["places"]) - 1
