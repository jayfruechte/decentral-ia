"""Round-trip a disposable identity through the actual browser file controls."""

import os
import secrets
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

from playwright.sync_api import sync_playwright

from packaged import free_port, wait_ready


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
    print("Identity backup, restore and restart passed")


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
        browser.close()
