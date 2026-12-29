"""Round-trip a disposable identity and check workspace isolation after restart."""

import json
import os
import secrets
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

import qrcode
from qrcode.image.pure import PyPNGImage
from playwright.sync_api import sync_playwright

from packaged import free_port, wait_ready


def check_swift_contact(command, browser, home):
    """Exercise QR import without creating a local identity or using a camera."""
    spec = Path(__file__).resolve().parents[2] / "docs/message-format"
    vector = json.loads((spec / "dia1-vectors-swift.json").read_text(encoding="utf8"))
    image = home / "swift.png"
    qrcode.make(vector["contact"], image_factory=PyPNGImage).save(str(image))
    station = secrets.token_hex(12)

    def check_revoked(page):
        contact = page.locator("strong", has_text="Swift-drill").locator("..")
        contact.filter(has_text="Revoked").wait_for()
        assert (
            contact.locator("code").inner_text().replace(" ", "")
            == vector["public_key"]
        )

    def scan(page):
        page.get_by_label("Contact QR image").set_input_files(image)
        page.get_by_text("Swift-drill · Valid signature", exact=True).wait_for()
        assert (
            page.locator("dialog code").first.inner_text().replace(" ", "")
            == vector["public_key"]
        )

    with workspace(command, browser, home, station) as page:
        scan(page)
        page.get_by_text("Contacts · 0", exact=True).wait_for()
        page.get_by_role("button", name="Confirm contact").click()
        page.get_by_text("Contacts · 1", exact=True).wait_for()

    with workspace(command, browser, home, station) as page:
        page.locator("strong", has_text="Swift-drill").wait_for()
        page.once("dialog", lambda dialog: dialog.accept())
        page.get_by_role("button", name="Revoke key").click()
        check_revoked(page)

    with workspace(command, browser, home, station) as page:
        check_revoked(page)
        scan(page)
        page.get_by_role("button", name="Confirm contact").click()
        page.get_by_role("alert").filter(has_text="already known or revoked").wait_for()
        check_revoked(page)
        page.get_by_text("Contacts · 1", exact=True).wait_for()
        # Reopen the same dialog and select the same file, without restarting.
        page.get_by_role("button", name="Close contacts").click()
        page.get_by_role("button", name="Contacts", exact=True).click()
        scan(page)
        page.get_by_role("button", name="Confirm contact").click()
        page.get_by_role("alert").filter(has_text="already known or revoked").wait_for()
        check_revoked(page)
    print("Swift contact QR import, confirmation and persistent revocation passed")


@contextmanager
def workspace(command, browser, home, name):
    # Separate temporary home on POSIX and Windows. Never touch the user's station.
    port = free_port()
    url = f"http://127.0.0.1:{port}"
    proc = subprocess.Popen(
        [*command, "--browser", "--port", str(port), "--workspace", name],
        env=dict(os.environ, HOME=str(home), USERPROFILE=str(home)),
        cwd=home,
    )
    try:
        state = wait_ready(proc, url + "/api/state")
        assert not state["demo"] and not state["radio"] and not state["testMesh"]
        assert (home / ".decentral-ia").is_dir()
        page = browser.new_page()
        try:
            page.goto(url)
            page.get_by_role("button", name="Contacts", exact=True).click()
            yield page
        finally:
            page.close()
    finally:
        proc.terminate()
        proc.wait(timeout=15)


def private_items(page):
    # Only inspect the disposable station the drill just started.
    assert page.request.get(page.url + "api/state").json()["entries"] == []
    response = page.request.get(page.url + "api/sketches")
    assert response.ok
    return response.json()


def draw_private_items(page):
    def click(name):
        page.get_by_role("button", name=name, exact=True).click()

    def save(kind, title):
        click("Save " + kind)
        page.locator(".savedItem").filter(has_text=title).wait_for()

    click("Close contacts")
    page.locator('canvas[data-ready="true"]').wait_for()
    click("Private map")
    click("Add note")
    page.mouse.click(750, 425)
    page.get_by_label("Private note text").fill("Café drill")
    save("note", "Café drill")
    for kind in ("line", "area"):
        click("Draw")
        page.mouse.click(720, 340)
        page.mouse.click(970, 350)
        if kind == "area":
            page.mouse.click(910, 490)
            click("Close shape")
        click("Save " + kind)
        title = "Private " + kind
        page.get_by_label(kind.capitalize() + " name").fill(title)
        save(kind, title)
    items = private_items(page)
    assert len(items) == 3
    area, line, note = items
    assert area["points"][0] == area["points"][-1] and len(area["points"]) == 4
    assert len(line["points"]) == 2 and len(note["points"]) == 1
    click("Contacts · On")
    return items


def check(command, browser, home):
    path = home / "drill.diakey"
    original, secret, replacement = (secrets.token_hex(18) for _ in range(3))
    source, destination = secrets.token_hex(12), secrets.token_hex(12)

    def button(name):
        page.get_by_role("button", name=name, exact=True).click()

    def fill(label, value):
        page.get_by_placeholder(label, exact=True).fill(value)

    def key():
        return page.locator("dialog code").first.inner_text().replace(" ", "")

    with workspace(command, browser, home, source) as page:
        fill("Callsign", "DRILL")
        fill("Passphrase · 12+ characters", original)
        button("Create identity")
        fingerprint = key()
        assert len(fingerprint) == 64
        originals = draw_private_items(page)
        button("Back up identity")
        fill("Current station passphrase", original)
        fill("New backup passphrase · 12+ characters", secret)
        fill("Repeat backup passphrase", secret + "x")
        button("Encrypt backup")
        error = page.locator(".identityFile [role=alert]")
        error.wait_for()
        fill("Repeat backup passphrase", secret)
        error.wait_for(state="detached")
        button("Encrypt backup")
        with page.expect_download() as download:
            button("Save .diakey file")
        download.value.save_as(path)
        assert path.read_bytes().startswith(b"DIABACK1")

    with workspace(command, browser, home, destination) as page:
        assert private_items(page) == []
        button("Restore from file")
        page.get_by_label("Identity file").set_input_files(path)
        fill("Backup passphrase", original)
        button("Review identity")
        error = page.locator(".identityFile [role=alert]")
        error.wait_for()
        fill("Backup passphrase", secret)
        error.wait_for(state="detached")
        button("Review identity")
        assert key() == fingerprint
        fill("New station passphrase · 12+ characters", replacement)
        fill("Repeat station passphrase", replacement)
        fill("Type RESTORE to confirm", "RESTORE")
        button("Restore identity")
        page.get_by_alt_text("Your signed contact QR").wait_for()
        assert key() == fingerprint

    with workspace(command, browser, home, destination) as page:
        fill("Passphrase · 12+ characters", replacement)
        button("Unlock signing")
        page.get_by_role("button", name="Lock signing").wait_for()
        assert key() == fingerprint
        assert private_items(page) == []
    print("Identity backup, restore and restart passed")

    with workspace(command, browser, home, source) as page:
        assert key() == fingerprint
        button("Close contacts")
        assert private_items(page) == originals
        page.get_by_label("Open note Café drill").wait_for()
        button("Private map")
        for item in originals:
            page.locator(".savedItem").filter(has_text=item["title"]).wait_for()
        page.locator(".savedItem").filter(has_text="Private area").click()
        page.locator(".privatePanel").get_by_text("inside").wait_for()
    print("Workspace isolation and private geometry after restart passed")


if __name__ == "__main__":
    command = (
        [Path(sys.argv[1]).resolve()]
        if len(sys.argv) > 1
        else [sys.executable, Path("run.py").resolve()]
    )
    with tempfile.TemporaryDirectory() as folder, sync_playwright() as playwright:
        browser = playwright.chromium.launch(
            executable_path=os.getenv("BROWSER_PATH"),
            args=["--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"],
        )
        check(command, browser, Path(folder))
        check_swift_contact(command, browser, Path(folder))
        browser.close()
