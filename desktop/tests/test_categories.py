import json
import re
import time
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from station import categories as c
from station.api import make_app
from station.protocol import interpret
from station.store import Store

ROOT = Path(__file__).resolve().parents[2]
SHARED = json.loads(
    (ROOT / "docs/message-format/custom-categories.json").read_text(encoding="utf8")
)
GARDEN = c.check("garden", "garden", "green", "Community garden")
HEADERS = {"X-Decentral": "1"}


@pytest.mark.parametrize("case", SHARED["codes"], ids=lambda x: x["about"])
def test_shared_codes(case):
    if case["categories"] is None:
        with pytest.raises(ValueError):
            c.read(case["code"])
    else:
        found = c.read(case["code"])
        assert found == case["categories"]
        assert c.read(c.write(found)) == found


def test_lists_match_the_format():
    assert c.ICONS == SHARED["icons"]
    assert c.COLORS == list(SHARED["colors"])
    assert c.RESERVED == set(SHARED["reserved"])
    source = (ROOT / "desktop/web/src/model.ts").read_text(encoding="utf8")
    names = re.search(r"icons: Record<string, LucideIcon> = \{(.*?)\};", source, re.S)
    assert re.findall(r"(\w+):", names[1]) == SHARED["icons"]
    colors = re.search(r"colors: Record<string, string> = \{(.*?)\};", source, re.S)
    assert dict(re.findall(r'(\w+): "(#\w+)"', colors[1])) == SHARED["colors"]


def test_defining_one_does_not_change_what_is_a_report():
    s = Store(":memory:")
    s.categories.merge([GARDEN])
    assert interpret("#GARDEN hose is broken").kind == "CHAT"
    s.add("#garden NOLOC | hose is broken")
    assert s.entries()[0]["kind"] == "GARDEN"
    assert s.entries()[0]["body"] == "#garden NOLOC | hose is broken"


def test_own_time_then_all_reports_never_other_tags():
    s = Store(":memory:")
    s.add("#GARDEN NOLOC | hose", now=time.time() - 5 * 3600)
    s.expiry(3, "OTHER")
    assert s.entries()[0]["expired"]
    with pytest.raises(ValueError):
        s.expiry(3, "GARDEN")
    s.categories.merge([GARDEN])
    assert not s.entries()[0]["expired"]
    s.expiry(3, "GARDEN")
    assert s.entries()[0]["expired"]
    s.expiry(None, "GARDEN")
    s.expiry(3, "ALL")
    assert s.entries()[0]["expired"]


def test_deleting_keeps_reports_and_clears_the_time():
    s = Store(":memory:")
    s.categories.merge([GARDEN])
    s.expiry(3, "GARDEN")
    s.add("#GARDEN NOLOC | hose")
    s.categories.delete("GARDEN")
    assert s.lifetimes() == {} and s.categories.listing() == []
    assert s.entries()[0]["kind"] == "GARDEN"


def test_merge_keeps_mine_unless_replaced():
    s = Store(":memory:").categories
    theirs = c.check("GARDEN", "pin", "gray", "Garden club")
    bees = c.check("BEES", "pin", "gray", "Bees")
    s.merge([GARDEN])
    s.merge([theirs, bees])
    assert s.listing() == [GARDEN, bees]
    s.merge([theirs], ["GARDEN"])
    assert s.listing() == [theirs, bees]
    s.merge([c.check(f"TAG{i}", "pin", "gray", "n") for i in range(10)])
    with pytest.raises(ValueError, match="up to 12"):
        s.merge([c.check("EXTRA", "pin", "gray", "n")])
    assert len(s.listing()) == 12


def test_broken_text_is_refused():
    with pytest.raises(ValueError):
        c.check("AB", "pin", "gray", "\ud800")


def test_api():
    with TestClient(make_app(":memory:"), base_url="http://127.0.0.1") as client:

        def post(**data):
            return client.post("/api/categories", json=data, headers=HEADERS)

        new = dict(action="save", tag="#garden ", name=" Community garden ")
        assert post(**new, icon="garden", color="green", isNew=True).status_code == 200
        assert client.get("/api/state").json()["categories"] == [GARDEN]
        assert "already used" in post(**new, isNew=True).json()["detail"]
        assert "already used" in post(action="save", tag="ROAD", name="x").text
        share = client.get("/api/categories").json()
        assert share["code"] == "DIC1:GARDEN|garden|green|Community garden"
        assert share["image"].startswith("data:image/png")
        assert post(action="read", code=share["code"]).json() == [GARDEN]
        assert post(action="read", code="DIC1:").status_code == 400
        assert post(action="delete", tag="GARDEN").status_code == 200
        assert client.get("/api/state").json()["categories"] == []
