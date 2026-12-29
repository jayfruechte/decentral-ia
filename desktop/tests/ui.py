import json
import os
import sys
import tempfile
from pathlib import Path

from playwright.sync_api import sync_playwright

# A computer without a graphics card draws maps slowly. DRILL_PATIENCE=5 waits five times as long.
SLOW = int(os.getenv("DRILL_PATIENCE", "1"))

with sync_playwright() as p:
    browser = p.chromium.launch(
        executable_path=__import__("os").getenv("BROWSER_PATH"),
        args=["--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"],
    )
    page = browser.new_page(viewport={"width": 1260, "height": 800})
    page.on("pageerror", lambda e: print(str(e)[:300]))
    page.on(
        "console",
        lambda m: print(m.text[:220]) if m.type in ("error", "warning") else None,
    )
    page.set_default_timeout(20000 * SLOW)
    page.goto(sys.argv[1])
    page.locator('canvas[data-ready="true"]').wait_for()
    page.locator(".pin").first.wait_for()
    page.screenshot(path=Path(tempfile.gettempdir()) / "decentral-ia-ui.png")
    assert not page.locator(".maperror").count()
    # Compact windows must keep the weather pin clickable and station text above the ruler.
    for width, height in [(960, 650), (1000, 700)]:
        page.set_viewport_size({"width": width, "height": height})
        page.reload()
        page.locator('canvas[data-ready="true"]').wait_for()
        page.get_by_label("Weather marker").click(trial=True, timeout=4000 * SLOW)
        page.get_by_label("Measure", exact=True).click()
        page.mouse.click(630, 330)
        page.mouse.click(750, 410)
        if width == 1000:
            page.mouse.click(800, 360)
        station = page.get_by_role("button", name="Station details")
        station.click()
        dialog = page.get_by_role("dialog", name="Station details")
        dialog.wait_for()
        assert dialog.evaluate(
            "el => el.matches(':modal') && el.contains(document.activeElement)"
        )
        page.locator(".heading h2").filter(has_text="Incident feed").wait_for()
        warning = page.locator(".dialog p").filter(has_text="cannot summon help")
        warning.scroll_into_view_if_needed()
        assert warning.evaluate("""el => {
            const r = el.getBoundingClientRect();
            return el.contains(document.elementFromPoint(r.left+10, r.bottom-8));
        }""")
        page.keyboard.press("Escape")
        dialog.wait_for(state="hidden")
        assert station.evaluate("el => el === document.activeElement")
        page.locator(".measure").wait_for()
    page.set_viewport_size({"width": 1260, "height": 800})
    page.reload()
    page.locator('canvas[data-ready="true"]').wait_for()
    # Search the title and body together without losing the query on Back.
    search = page.get_by_role("searchbox", name="Search reports")
    search.fill("BRIDGE   closure")
    page.locator("button.item").filter(has_text="Lane closed by the bridge").wait_for()
    assert page.locator("button.item").count() == 1
    page.get_by_label("Road closure marker").wait_for()
    assert page.locator(".pin").count() == 1
    page.get_by_text("Lane closed by the bridge").click()
    page.get_by_role("button", name="Back to reports").click()
    assert search.input_value() == "BRIDGE   closure"
    search.press("Escape")
    page.get_by_label("Weather marker").wait_for()
    # The map can replay previous arrivals while the feed stays live.
    page.get_by_label("Look back", exact=True).click()
    slider = page.get_by_label("Map time")
    page.get_by_label("History span").select_option("24")
    slider.press("Home")
    page.locator(".pin").first.wait_for(state="detached")
    page.get_by_text("Smoke reported near intersection").wait_for()
    page.get_by_label("Play", exact=True).click()
    page.get_by_label("Pause", exact=True).click()
    slider.press("End")
    page.locator(".pin").first.wait_for()
    page.get_by_text("Return to live").click()
    slider.wait_for(state="detached")
    page.get_by_label("Look back", exact=True).click()
    page.get_by_text("Smoke reported near intersection").click()
    slider.wait_for(state="detached")
    page.get_by_text("Verify", exact=True).click()
    page.get_by_placeholder("Search reports").wait_for()
    page.get_by_role("button", name="Review").click()
    page.get_by_text("Tree across sidewalk", exact=False).click()
    page.get_by_text("Set location on map").click()
    page.locator("#map-keyboard").filter(has_text="saves location").wait_for()
    with page.expect_response("**/api/entries/*") as placed:
        page.keyboard.press("Enter")
    assert placed.value.ok
    page.get_by_role("button", name="New report").click()
    page.get_by_placeholder("6th Ave & University Ave").fill("6th & University")
    page.get_by_text("#FIRE 41.60080,-93.62576", exact=True).wait_for()
    page.get_by_text("Only match within 10 km", exact=False).wait_for()
    page.mouse.click(760, 450)
    page.get_by_placeholder("What did you observe?").fill("UI drill")
    station.click()
    dialog.get_by_role("button", name="Close", exact=True).click()
    assert page.get_by_placeholder("What did you observe?").input_value() == "UI drill"
    report = page.locator("button.item").filter(has_text="UI drill")
    page.get_by_text("Add to drill").click()
    report.get_by_text("Pending", exact=True).wait_for()
    report.click()
    page.get_by_text("Decline", exact=True).click()
    report.get_by_text("Declined", exact=True).wait_for()
    report.click()
    page.get_by_text("Restore", exact=True).click()
    report.get_by_text("Pending", exact=True).wait_for()
    import base64
    import secrets

    page.get_by_role("button", name="Contacts", exact=True).click()
    page.get_by_placeholder("Callsign").fill("Demo")
    page.get_by_placeholder("Passphrase", exact=False).fill(secrets.token_hex(16))
    page.get_by_role("button", name="Create identity").click()
    img = page.get_by_alt_text("Your signed contact QR")
    img.wait_for()
    png = base64.b64decode(img.get_attribute("src").split(",")[1])
    page.get_by_label("Contact QR image").set_input_files(
        {"name": "test.png", "mimeType": "image/png", "buffer": png}
    )
    page.get_by_text("Demo · Valid signature").wait_for()
    page.get_by_role("button", name="Close contacts").click()
    page.get_by_role("button", name="New report").click()
    page.get_by_placeholder("What did you observe?").fill("Signed drill")
    page.get_by_text("Add to drill").click()
    page.locator("button.item").filter(has_text="Signed drill").get_by_text(
        "App-signed", exact=False
    ).wait_for()
    page.locator("button.item").filter(has_text="Signed drill").click()
    page.get_by_role("button", name="Add follow-up").click()
    page.get_by_label("Follow-up type").select_option("Ended")
    details = page.get_by_label("Follow-up details")
    details.fill("é" * 80)
    save = page.get_by_role("button", name="Save locally")
    assert save.is_disabled()
    details.fill("Lane reopened")
    save.click()
    page.locator(".update").filter(has_text="Same signer").wait_for()
    page.get_by_text("Reported ended", exact=True).wait_for()
    assert page.locator(".updates").evaluate(
        "el => el.offsetHeight < 350 && el.scrollWidth <= el.clientWidth"
    )
    page.get_by_text("Pending", exact=True).first.wait_for()
    # Hide a category, find it under History, then bring everything back.
    page.get_by_role("button", name="Reports", exact=True).click()
    page.get_by_text("Filters", exact=True).click()
    water = page.locator(".filterpanel label.check").filter(has_text="Water")
    water.locator("input").uncheck()
    hidden = page.locator("button.item").filter(has_text="Water main repair")
    hidden.wait_for(state="detached")
    page.get_by_label("Look back", exact=True).click()
    page.locator(".timeline").get_by_text("1 filtered out").wait_for()
    page.get_by_text("Return to live").click()
    page.get_by_role("button", name="History (1)").click()
    hidden.wait_for()
    page.get_by_role("button", name="Show everything").click()
    page.get_by_role("button", name="History", exact=False).wait_for(state="detached")
    hidden.wait_for()
    # Far reports leave the map by distance and come back.
    page.locator(".filterpanel label").filter(has_text="Only within").locator(
        "select"
    ).select_option("1")
    page.get_by_role("button", name="History", exact=False).wait_for()
    page.get_by_role("button", name="Show everything").click()
    page.get_by_role("button", name="History", exact=False).wait_for(state="detached")
    # Two reports on one corner are offered as a list.
    for note in ("Pile one", "Pile two"):
        page.get_by_role("button", name="New report").click()
        page.get_by_placeholder("6th Ave & University Ave").fill("41.58000,-93.66000")
        page.get_by_text("#FIRE 41.58000,-93.66000", exact=True).wait_for()
        page.get_by_placeholder("What did you observe?").fill(note)
        page.get_by_text("Add to drill").click()
        page.locator("button.item").filter(has_text=note).wait_for()
    page.locator(".pin").filter(has_text="2").first.click(force=True)
    page.get_by_text("2 reports here").wait_for()
    page.locator(".pile").get_by_role("button", name="Pile one", exact=False).click()
    page.get_by_text("Verify", exact=True).wait_for()
    page.get_by_role("button", name="Group them").click()
    page.get_by_text("Grouped on this map").wait_for()
    page.locator(".groupSources").get_by_text("1 source", exact=True).wait_for()
    page.locator(".groupSources").get_by_text("you", exact=True).wait_for()
    page.get_by_role("button", name="Remove from group").click()
    page.get_by_text("Grouped on this map").wait_for(state="detached")
    assert not page.get_by_text("Same incident?").count()
    page.get_by_text("Accept without verifying").click()
    page.locator("button.item").filter(has_text="Pile one").get_by_text(
        "Accepted · Unverified"
    ).wait_for()
    page.get_by_role("button", name="Reports", exact=True).click()
    page.get_by_role("button", name="Chat", exact=True).click()
    page.get_by_placeholder("Write a message").fill("Located chat")
    page.get_by_label("Location to add, optional").fill("6th & University")
    page.get_by_text("Add to drill").click()
    page.get_by_text("Located chat @ 41.60080,-93.62576").wait_for()
    # Measure between two clicks, then leave measuring.
    page.get_by_role("button", name="Measure", exact=True).click()
    page.mouse.click(700, 500)
    page.mouse.click(860, 500)
    page.locator(".measure b").filter(has_text=" mi").wait_for()
    done = page.locator(".measure").get_by_role("button", name="Done")
    page.once("dialog", lambda dialog: dialog.dismiss())
    done.click()
    page.once("dialog", lambda dialog: dialog.accept())
    done.click()
    page.get_by_role("button", name="Private map", exact=True).click()
    page.get_by_text("Add note", exact=True).click()
    # Keyboard placement uses the focused map, never an unrelated form field.
    canvas = page.locator("canvas.maplibregl-canvas")
    assert canvas.evaluate("el => el === document.activeElement")
    page.locator(".mapCross").wait_for()
    page.keyboard.press("Enter")
    page.get_by_placeholder("Private note text").fill("Drill meetup")
    page.get_by_text("Save note", exact=True).click()
    page.locator(".savedItem").filter(has_text="Drill meetup").wait_for()
    page.get_by_text("Draw", exact=True).click()
    assert canvas.evaluate("el => el === document.activeElement")
    page.keyboard.press("Enter")
    center = page.locator("#map-keyboard div").inner_text()
    page.keyboard.press("ArrowRight")
    page.wait_for_function(
        "old => document.querySelector('#map-keyboard div')?.innerText !== old",
        arg=center,
    )
    page.keyboard.press("Enter")
    page.get_by_text("Save line", exact=True).wait_for()
    page.mouse.click(950, 340)
    # Reporting should pause an in-progress measurement, not destroy it.
    distance = page.locator(".measure b").inner_text()
    page.get_by_role("button", name="New report").click()
    page.get_by_text("Private work paused").wait_for()
    page.mouse.click(740, 510)
    assert "," in page.get_by_placeholder("6th Ave & University Ave").input_value()
    page.get_by_role("button", name="Back", exact=True).click()
    assert page.locator(".measure b").inner_text() == distance
    page.get_by_text("Save line", exact=True).click()
    page.get_by_placeholder("Line name").fill("Drill walk")
    page.get_by_text("Save line", exact=True).click()
    page.locator(".savedItem").filter(has_text="Drill walk").wait_for()
    page.reload()
    page.locator(".notePin").first.wait_for()
    page.get_by_role("button", name="Private map", exact=True).click()
    page.locator(".savedItem").filter(has_text="Drill walk").wait_for()
    page.get_by_label("Hide private items").click()
    page.locator(".notePin").first.wait_for(state="detached")
    page.get_by_label("Show private items").click()
    page.locator(".notePin").first.wait_for()
    page.get_by_text("Draw", exact=True).click()
    for x, y in [(660, 330), (980, 350), (930, 530)]:
        page.mouse.click(x, y)
    page.get_by_text("Close shape", exact=True).click()
    page.locator(".measure").get_by_text("inside").wait_for()
    page.get_by_text("Undo", exact=True).click()
    page.get_by_text("Close shape", exact=True).click()
    page.get_by_text("Save area", exact=True).click()
    page.get_by_placeholder("Area name").fill("Drill zone")
    page.get_by_text("Save area", exact=True).click()
    zone = page.locator(".savedItem").filter(has_text="Drill zone")
    zone.wait_for()
    page.reload()
    page.locator(".notePin").first.wait_for()
    page.get_by_role("button", name="Private map", exact=True).click()
    zone.click()
    page.locator(".privatePanel").get_by_text("inside").wait_for()
    assert not page.locator(".maperror").count()
    page.get_by_label("Close private map").click()
    # Dragging draws a circle or a freehand area instead of moving the map.
    page.get_by_role("button", name="Measure", exact=True).click()
    page.get_by_label("Draw with").select_option("circle")
    page.mouse.move(800, 400)
    page.mouse.down()
    page.mouse.move(860, 430, steps=5)
    page.mouse.up()
    page.locator(".measure b").filter(has_text="radius").wait_for()
    page.locator(".measure").get_by_text("Undo", exact=True).click()
    page.get_by_label("Draw with").select_option("freehand")
    page.mouse.move(760, 360)
    page.mouse.down()
    for x, y in [(900, 360), (900, 470), (760, 470), (763, 365)]:
        page.mouse.move(x, y, steps=8)
    page.mouse.up()
    page.locator(".measure").get_by_text("Save area", exact=True).wait_for()
    page.once("dialog", lambda dialog: dialog.accept())
    page.locator(".measure").get_by_role("button", name="Done").click()
    page.get_by_role("button", name="Private map", exact=True).click()
    page.get_by_label("Close private map").click()
    page.get_by_role("button", name="Private map", exact=True).click()
    page.set_viewport_size({"width": 800, "height": 700})
    page.locator(".savedItem").filter(has_text="Drill walk").click()
    title = page.get_by_placeholder("Line name")
    title.fill("Unsaved edit")
    legend = page.get_by_label("Map legend")
    legend.click()
    page.locator(".legend").wait_for()
    title.wait_for(state="hidden")
    legend.click()
    title.wait_for()
    assert title.input_value() == "Unsaved edit"
    page.get_by_role("button", name="New report").click()
    title.wait_for(state="hidden")
    location = page.get_by_placeholder("6th Ave & University Ave")
    location.fill("")
    page.mouse.click(640, 420)
    assert "," in location.input_value()
    page.get_by_role("button", name="Back", exact=True).click()
    assert title.input_value() == "Unsaved edit"
    page.once("dialog", lambda dialog: dialog.dismiss())
    page.get_by_label("Close private map").click()
    assert title.input_value() == "Unsaved edit"
    page.once("dialog", lambda dialog: dialog.accept())
    page.get_by_label("Close private map").click()
    title.wait_for(state="detached")
    # Independent browser windows can share one local station on Linux.
    other = browser.new_page()
    other.goto(sys.argv[1])
    for tab in (page, other):
        tab.get_by_role("button", name="Private map", exact=True).click()
        tab.locator(".savedItem").filter(has_text="Drill walk").click()
    title.fill("First window route")
    page.get_by_text("Save line", exact=True).click()
    page.locator(".savedItem").filter(has_text="First window route").wait_for()
    other.get_by_placeholder("Line name").fill("Second window route")
    other.get_by_text("Save line", exact=True).click()
    other.get_by_role("alert").filter(has_text="changed in another window").wait_for()
    assert other.get_by_placeholder("Line name").input_value() == "Second window route"
    other.get_by_text("Save as copy", exact=True).click()
    for name in ("First window route", "Second window route"):
        other.locator(".savedItem").filter(has_text=name).wait_for()
    other.close()
    # A shared layer is looked at first, and never joins the private map.
    shared = browser.new_page(viewport={"width": 960, "height": 650})
    shared.set_default_timeout(8000 * SLOW)
    shared.on("dialog", lambda d: d.accept())
    shared.goto(sys.argv[1])
    shared.locator('canvas[data-ready="true"]').wait_for()
    examples = json.loads(
        (
            Path(__file__).resolve().parents[2]
            / "docs/message-format/shared-layers-vectors.json"
        ).read_text(encoding="utf-8")
    )
    before = shared.request.get(sys.argv[1].rstrip("/") + "/api/sketches").json()

    def give(text):
        shared.get_by_label("Open a .dialayer file").set_input_files(
            {
                "name": "party.dialayer",
                "mimeType": "application/octet-stream",
                "buffer": text.encode(),
            }
        )

    shared.get_by_role("button", name="Shared layers").click()
    give(examples["refuse"][0]["file"])
    shared.get_by_role("alert").filter(has_text="changed or damaged").wait_for()
    give(examples["accept"][0]["file"])
    party = shared.get_by_role("dialog", name="Block party")
    party.get_by_text("someone not in Contacts").wait_for()
    assert shared.locator(".notePin.shared").count() == 0
    party.get_by_role("button", name="Add to my map").click()
    party.get_by_role("button", name="Show on map").click()
    shared.locator(".notePin.shared").wait_for()
    assert (
        shared.request.get(sys.argv[1].rstrip("/") + "/api/sketches").json() == before
    )
    shared.get_by_role("button", name="Shared note Water table").click()
    party.get_by_role("button", name="Remove").click()
    shared.locator(".notePin.shared").wait_for(state="detached")
    shared.close()
    # Antennas are where radios say they are, never incident records.
    radios = browser.new_page(viewport={"width": 960, "height": 650})
    radios.set_default_timeout(8000 * SLOW)
    radios.goto(sys.argv[1])
    radios.locator('canvas[data-ready="true"]').wait_for()
    assert radios.locator(".antennaMarker").count() == 4
    radios.get_by_role("button", name="Radio · Drill neighbor A · 2 radios here").click()
    antennas = radios.get_by_role("dialog", name="2 radios here")
    assert antennas.locator(".placeResults button").count() == 2
    antennas.get_by_role("button", name="Drill neighbor A").click()
    antennas = radios.get_by_role("dialog", name="Drill neighbor A")
    antennas.get_by_text("Approximate · within about").wait_for()
    antennas.get_by_role("button", name="Show on map").click()
    antennas.wait_for(state="hidden")
    radios.get_by_label("Measure", exact=True).click()
    radios.locator(".antennaMarker").first.wait_for(state="detached")
    radios.get_by_label("Stop measuring").click()
    radios.locator(".antennaMarker").first.wait_for()
    radios.get_by_role("button", name="Radio antennas").click()
    radios.get_by_role("dialog", name="Radio antennas").get_by_role("checkbox").uncheck()
    radios.keyboard.press("Escape")
    radios.locator(".antennaMarker").first.wait_for(state="detached")
    radios.close()
    # Useful places are offline map data, never incident records.
    places = browser.new_page(viewport={"width": 960, "height": 650})
    places.set_default_timeout(8000 * SLOW)
    places.goto(sys.argv[1])
    places.locator('canvas[data-ready="true"]').wait_for()
    state_url = sys.argv[1].rstrip("/") + "/api/state"
    initial = places.request.get(state_url).json()["entries"]
    launch = places.get_by_role("button", name="Useful places")
    launch.click()
    directory = places.get_by_role("dialog", name="Useful places")
    directory.get_by_role("button", name="Fire stations", exact=True).click()
    directory.get_by_label("Search useful places").fill("2715 Dean")
    result = directory.locator(".placeResults button")
    result.wait_for()
    assert result.count() == 1 and "Des Moines Fire Department" in result.inner_text()
    assert directory.evaluate("el => el.scrollWidth <= el.clientWidth")
    result.click()
    places.get_by_text("41.59091, -93.56400").wait_for()
    places.get_by_role("button", name="Show on map", exact=True).click()
    places.locator(".usefulMarker").first.wait_for()
    assert places.request.get(state_url).json()["entries"] == initial
    launch.click()
    directory.get_by_role("button", name="Hide all").click()
    places.keyboard.press("Escape")
    places.locator(".usefulMarker").first.wait_for(state="detached")
    assert launch.evaluate("el => document.activeElement === el")
    places.get_by_role("button", name="Offline maps").click()
    places.get_by_label("Add or replace").set_input_files(
        Path(__file__).resolve().parents[1] / "maps/story-county.diamap"
    )
    ames = places.locator(".regionRow").filter(has_text="Ames")
    ames.get_by_text("Set home").click()
    ames.get_by_text("Home", exact=True).wait_for()
    with places.expect_response(
        lambda r: "/api/maps/story-county/" in r.url and r.status == 200
    ):
        ames.get_by_text("Show on map").click()
    places.reload()
    places.locator('canvas[data-ready="true"]').wait_for()
    places.get_by_role("button", name="Offline maps").click()
    ames.get_by_text("Home", exact=True).wait_for()
    places.once("dialog", lambda d: d.accept())
    ames.get_by_text("Remove").click()
    ames.wait_for(state="detached")
    places.keyboard.press("Escape")
    coverage = places.get_by_role("button", name="Radio coverage")
    coverage.click()
    places.get_by_role("button", name="See coverage").click()
    places.locator(".mapKey").wait_for()
    coverage.click()
    places.once("dialog", lambda dialog: dialog.accept())
    places.get_by_role("button", name="Delete coverage").click()
    places.get_by_text("Show coverage · 0 squares").wait_for()
    places.locator(".mapKey").wait_for(state="detached")
    assert places.request.get(state_url).json()["entries"] == initial
    places.keyboard.press("Escape")
    places.get_by_role("button", name="Share reports").click()
    places.get_by_text("Prepare file").click()
    with places.expect_download() as download:
        places.locator(".transfer[open] .primary").click()
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "test.diareports"
        download.value.save_as(path)
        places.get_by_label("Import .diareports").set_input_files(path)
        places.get_by_text("0 new (0 signed)", exact=False).wait_for()
        places.get_by_text("Import into ", exact=False).last.click()
        places.get_by_text("Imported ·", exact=False).wait_for()
    assert places.request.get(state_url).json()["entries"] == initial
    places.keyboard.press("Escape")
    # A demo can read a transaction, but has no radio to send it.
    vectors = Path(__file__).resolve().parents[2] / "docs/message-format"
    example = json.loads(
        (vectors / "bitcoin-relay-vectors.json").read_text(encoding="utf8")
    )["transactions"][0]
    places.get_by_role("button", name="Bitcoin transactions", exact=True).click()
    relay = places.get_by_role("dialog", name="Bitcoin transactions")
    raw = relay.get_by_label("Signed transaction, as hex")
    raw.fill("70736274ff0100")
    relay.get_by_text("Check it").click()
    relay.get_by_role("alert").filter(has_text="unfinished transaction").wait_for()
    raw.fill(example["raw"])
    relay.get_by_text("Check it").click()
    relay.get_by_text(example["txid"]).wait_for()
    relay.get_by_text(example["outputs"][0]["address"]).wait_for()
    assert relay.get_by_role("button", name="Send by radio").is_disabled()
    assert relay.evaluate("el => el.scrollWidth <= el.clientWidth")
    places.screenshot(path=Path(tempfile.gettempdir()) / "decentral-ia-bitcoin.png")
    assert not places.request.get(state_url.replace("state", "bitcoin")).json()[
        "relays"
    ]
    places.keyboard.press("Escape")
    # Name a category, send with it, share it as a QR code and read that back.
    places.get_by_role("button", name="New report").first.click()
    places.get_by_role("button", name="Your categories").first.click()
    mine = places.get_by_role("dialog", name="Your categories")
    mine.get_by_role("button", name="Add a category").click()
    mine.get_by_label("Name", exact=True).fill("Community garden")
    mine.get_by_label("Tag", exact=True).fill("road")
    mine.get_by_role("button", name="Save").click()
    mine.get_by_role("alert").filter(has_text="already used").wait_for()
    mine.get_by_label("Tag", exact=True).fill("garden")
    mine.get_by_role("button", name="garden", exact=True).click()
    places.screenshot(path=Path(tempfile.gettempdir()) / "decentral-ia-category.png")
    mine.get_by_role("button", name="Save").click()
    mine.get_by_text("#GARDEN").wait_for()
    mine.get_by_role("button", name="Show the code").click()
    picture = mine.get_by_alt_text("Your categories as a QR code")
    data = picture.get_attribute("src").split(",")[1]
    mine.get_by_label("Photo of a QR code").set_input_files(
        dict(name="code.png", mimeType="image/png", buffer=base64.b64decode(data))
    )
    mine.get_by_text("You already have this one.").wait_for()
    assert mine.get_by_role("button", name="Add these").is_disabled()
    assert mine.evaluate("el => el.scrollWidth <= el.clientWidth")
    places.screenshot(path=Path(tempfile.gettempdir()) / "decentral-ia-share.png")
    mine.get_by_role("button", name="Close your categories").click()
    places.locator(".form select").first.select_option("GARDEN")
    places.get_by_label("Location", exact=True).fill("41.60000,-93.62500")
    places.get_by_label("Description").fill("Hose is broken")
    places.get_by_role("button", name="Add to drill").click()
    places.get_by_role("button", name="Community garden marker").wait_for()
    places.screenshot(path=Path(tempfile.gettempdir()) / "decentral-ia-garden.png")
    # Deleting it leaves the report under its tag.
    places.on("dialog", lambda d: d.accept())
    places.get_by_role("button", name="New report").first.click()
    places.get_by_role("button", name="Your categories").first.click()
    mine.get_by_role("button", name="Edit Community garden").click()
    mine.get_by_role("button", name="Delete").click()
    places.get_by_role("button", name="#GARDEN marker").wait_for()
    # The demo explains sync but can't turn it on.
    places.keyboard.press("Escape")
    places.get_by_role("button", name="Station details").click()
    places.get_by_role("button", name="Sync with your iPhone").click()
    syncing = places.get_by_role("dialog", name="Sync with your iPhone")
    assert syncing.get_by_role("button", name="Not available").is_disabled()
    assert syncing.evaluate("el => el.scrollWidth <= el.clientWidth")
    places.close()
    print("UI drill passed")
    browser.close()
