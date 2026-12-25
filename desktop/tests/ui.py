import sys
import tempfile
from pathlib import Path

from playwright.sync_api import sync_playwright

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
    page.set_default_timeout(20000)
    page.goto(sys.argv[1])
    page.locator('canvas[data-ready="true"]').wait_for()
    page.locator(".pin").first.wait_for()
    page.screenshot(path=Path(tempfile.gettempdir()) / "decentral-ia-ui.png")
    assert not page.locator(".maperror").count()
    page.get_by_text("Smoke reported near intersection").click()
    page.get_by_text("Verify", exact=True).click()
    page.get_by_placeholder("Search reports").wait_for()
    page.get_by_role("button", name="Review").click()
    page.get_by_text("Tree across sidewalk", exact=False).click()
    page.get_by_text("Set location on map").click()
    with page.expect_response("**/api/entries/*") as placed:
        page.mouse.click(730, 320)
    assert placed.value.ok
    page.get_by_role("button", name="New report").click()
    page.get_by_placeholder("6th Ave & University Ave").fill("6th & University")
    page.get_by_text("#FIRE 41.60080,-93.62576", exact=True).wait_for()
    page.get_by_text("Only match within 10 km", exact=False).wait_for()
    page.mouse.click(760, 450)
    page.get_by_placeholder("What did you observe?").fill("UI drill")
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
    # Hide a category, find it under History, then bring everything back.
    page.get_by_role("button", name="Reports", exact=True).click()
    page.get_by_text("Filters", exact=True).click()
    water = page.locator(".filterpanel label.check").filter(has_text="Water")
    water.locator("input").uncheck()
    hidden = page.locator("button.item").filter(has_text="Water main repair")
    hidden.wait_for(state="detached")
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
    page.locator(".measure").get_by_role("button", name="Done").click()
    page.get_by_role("button", name="Private map", exact=True).click()
    page.get_by_text("Add note", exact=True).click()
    page.mouse.click(800, 500)
    page.get_by_placeholder("Private note text").fill("Drill meetup")
    page.get_by_text("Save note", exact=True).click()
    page.locator(".savedItem").filter(has_text="Drill meetup").wait_for()
    page.get_by_text("Draw line", exact=True).click()
    page.mouse.click(720, 450)
    page.mouse.click(890, 490)
    page.mouse.click(950, 340)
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
    print("UI drill passed")
    browser.close()
