"""Exercise the extracted preview away from the build directory."""

import json
import os
import platform
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path
from urllib.request import Request, urlopen


SLOW = int(os.getenv("DRILL_PATIENCE", "1"))


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def wait_ready(proc, url):
    for _ in range(120):
        if proc.poll() is not None:
            raise RuntimeError(f"Station exited with code {proc.returncode}")
        try:
            with urlopen(url, timeout=2) as response:
                return json.load(response)
        except OSError:
            time.sleep(0.5)
    raise TimeoutError(url)


def mesh_drill(command, mesh):
    """Send through the real TCP adapter between two independent station processes."""
    with ExitStack() as stack:

        def start(args, stdout=None):
            proc = subprocess.Popen(
                args, cwd=mesh.parent, stdin=subprocess.PIPE, stdout=stdout
            )
            stack.callback(proc.wait, timeout=15)
            stack.callback(proc.terminate)
            return proc

        # Never join a developer's running iPhone simulator on port 4403.
        mesh_port = str(free_port())
        mesh_command = [
            sys.executable,
            "-X",
            "utf8",
            "-u",
            mesh,
            "--this-computer-only",
            "--port",
            mesh_port,
        ]

        def start_mesh():
            # Wait for this child's post-bind announcement, not just a port
            # accepting connections. A bind failure must not reach other users.
            log = stack.enter_context(tempfile.TemporaryFile())
            proc = start(mesh_command, stdout=log)
            for _ in range(100):
                if proc.poll() is not None:
                    break
                if log.tell():
                    log.seek(0)
                    first = log.readline()
                    log.seek(0, 2)
                    if f"127.0.0.1, port {mesh_port}.".encode() in first:
                        return proc
                time.sleep(0.1)
            raise RuntimeError("Isolated simulator failed to start")

        simulator = start_mesh()
        stations = []
        for _ in range(2):
            port = free_port()
            url = f"http://127.0.0.1:{port}/api/"
            proc = start(
                [
                    *command,
                    "--test-mesh",
                    "--test-mesh-port",
                    mesh_port,
                    "--browser",
                    "--port",
                    str(port),
                ]
            )
            for _ in range(60):
                state = wait_ready(proc, url + "state")
                assert state["testMesh"] and state["channel"] == 1
                assert simulator.poll() is None
                if state["status"] == "Connected":
                    break
                time.sleep(0.5)
            else:
                raise RuntimeError(state["status"])
            stations.append((proc, url))

        def post(index, endpoint, **payload):
            req = Request(
                stations[index][1] + endpoint,
                data=json.dumps(payload).encode(),
                headers={"Content-Type": "application/json", "X-Decentral": "1"},
            )
            with urlopen(req, timeout=10) as res:
                return json.load(res)

        # A note and a closed line must stay local even on connected stations.
        point = [-93.62, 41.58]
        post(0, "sketches", kind="note", title="Private drill", points=[point])
        post(
            0,
            "sketches",
            kind="line",
            title="Private zone",
            points=[point, [-93.61, 41.58], [-93.61, 41.59], point],
        )
        assert len(wait_ready(stations[0][0], stations[0][1] + "sketches")) == 2

        def contact(index, **payload):
            return post(index, "contacts", **payload)

        identity = contact(
            0, action="create", name="Demo", password=os.urandom(18).hex()
        )
        peer = contact(1, action="preview", code=identity["code"])
        contact(1, action="confirm", code=identity["code"], pk=peer["pk"])
        for sender, receiver in [(0, 1), (1, 0)]:
            text = f"#SUPPLIES 41.58638,-93.67435 | Café drill {sender}"
            req = Request(
                stations[sender][1] + "messages",
                data=json.dumps(
                    {"text": text, "transmit": True, "signed": sender == 0}
                ).encode(),
                headers={"Content-Type": "application/json", "X-Decentral": "1"},
            )
            with urlopen(req, timeout=5) as response:
                assert response.status == 200
            proc, url = stations[receiver]
            for _ in range(100):
                received = [
                    r
                    for r in wait_ready(proc, url + "state")["entries"]
                    if r["origin"] == "Mesh" and r["body"].startswith(text)
                ]
                if received:
                    (report,) = received
                    assert report["status"] == "Pending"
                    if sender == 0:
                        if report["source"] != "App-signed":
                            time.sleep(0.25)
                            continue
                        assert (
                            report["callsign"] == "Demo"
                            and report["signer"] == peer["pk"]
                        )
                    else:
                        assert report["source"] == "Unsigned" and report["body"] == text
                    assert (report["lat"], report["lon"]) == (41.58638, -93.67435)
                    break
                time.sleep(0.25)
            else:
                raise AssertionError("Missing radio report")
        assert wait_ready(stations[1][0], stations[1][1] + "sketches") == []
        for proc, url in stations:
            rows = wait_ready(proc, url + "state")["entries"]
            assert len(rows) == 2 and all(
                r["body"].startswith("#SUPPLIES ") for r in rows
            )
        print("Two-way packaged test mesh and private map isolation passed")
        group_drill(
            stations[1][1],
            simulator,
            lambda: contact(1, action="revoke", pk=peer["pk"]),
        )
        for index, (proc, url) in enumerate(stations):
            rows = wait_ready(proc, url + "state")["entries"]
            assert len(rows) == 3
            assert all(r["status"] == "Pending" for r in rows)
            assert all(bool(r["incident"]) == (index == 1) for r in rows)
        print("Three-source group, revocation and independent review passed")
        simulator.terminate()
        simulator.wait(timeout=10)
        reconnect_drill(stations, post, start_mesh)


def reconnect_drill(stations, post, restart):
    """Lose the TCP mesh while both station processes keep running."""

    def until(index, condition, reason):
        proc, url = stations[index]
        deadline = time.monotonic() + 45
        while time.monotonic() < deadline:
            state = wait_ready(proc, url + "state")
            if condition(state):
                return state
            time.sleep(0.25)
        raise AssertionError(f"{reason} (station {index}, {state['status']})")

    for index in range(2):
        until(
            index,
            lambda s: s["status"].startswith(("Reconnecting", "Retrying")),
            "No disconnect",
        )

    rid = post(
        0, "messages", text="#ROAD NOLOC | Offline drill", signed=True, transmit=True
    )

    def queued_report(state):
        return next(r for r in state["entries"] if r["id"] == rid)

    initial = until(
        0, lambda s: queued_report(s)["delivery"] == "Queued", "Missing queued report"
    )
    assert queued_report(initial)["phase"] == 0
    simulator = restart()
    for index in range(2):
        until(index, lambda s: s["status"] == "Connected", "No reconnect")
        assert simulator.poll() is None

    # Either station may reconnect first. Prove reception separately with a
    # fresh transmission once both are present, never from a local send status.
    body = "#INFO NOLOC | Return path drill"
    post(1, "messages", text=body, transmit=True)
    until(
        0,
        lambda s: any(
            r["origin"] == "Mesh" and r["body"] == body for r in s["entries"]
        ),
        "No inbound report after reconnect",
    )
    final = until(
        0, lambda s: queued_report(s)["delivery"] == "Simulated", "Queue did not drain"
    )
    assert queued_report(final)["phase"] == 1
    assert queued_report(final)["body"] == queued_report(initial)["body"]
    assert len(wait_ready(stations[0][0], stations[0][1] + "sketches")) == 2
    print("Disconnect, offline signed queue, reconnect and return path passed")

    original = next(r for r in final["entries"] if r["body"] == body)
    reply = "Ended " + original["target"] + " | Return path clear"
    post(0, "messages", text=reply, signed=True, transmit=True)
    remote = until(
        1,
        lambda s: any(
            r["origin"] == "Mesh" and r["body"].startswith(reply) and r["signer"]
            for r in s["entries"]
        ),
        "Missing signed follow-up",
    )
    target = next(r for r in remote["entries"] if r["body"] == body)
    assert target["status"] == "Pending" and not target["lat"]
    assert target["followUps"][0]["word"] == "Ended"
    print("Signed follow-up to an unsigned radio transmission passed")


def group_drill(api, simulator, revoke):
    """Combine a local report, a signed contact and a simulated standard client."""
    from playwright.sync_api import sync_playwright

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(
            executable_path=os.getenv("BROWSER_PATH"),
            args=["--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"],
        )
        page = browser.new_page(viewport={"width": 960, "height": 650})
        page.goto(api.removesuffix("api/"))
        search = page.get_by_role("searchbox", name="Search reports")
        search.fill("Demo Café")
        page.locator("button.item").filter(has_text="Café drill 0").wait_for()
        assert page.locator("button.item").count() == 1
        search.press("Escape")
        page.locator("button.item").filter(has_text="Café drill 1").click()
        group = page.get_by_role("button", name="Group them", exact=True)
        group.click()
        sources = page.locator(".groupSources")
        sources.get_by_text("you · 1 contact", exact=True).wait_for()
        simulator.stdin.write(b"#SUPPLIES 41.58638,-93.67435 | Third source drill\n")
        simulator.stdin.flush()
        group.click()
        sources.get_by_text("3 sources", exact=True).wait_for()
        sources.get_by_text(
            "you · 1 contact · 1 radio without an app key", exact=True
        ).wait_for()
        revoke()
        sources.get_by_text("Excluded 1 revoked key", exact=True).wait_for()
        sources.get_by_text("2 sources", exact=True).wait_for()
        browser.close()


def windows_window(exe):
    """Check the actual WebView2 window on an isolated CI runner."""
    from playwright.sync_api import sync_playwright

    port = free_port()
    endpoint = f"http://127.0.0.1:{port}"
    flags = f"--remote-debugging-port={port} --enable-unsafe-swiftshader --ignore-gpu-blocklist"
    proc = subprocess.Popen(
        [exe, "--demo"],
        cwd=exe.parent,
        env=dict(os.environ, WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=flags),
    )
    try:
        wait_ready(proc, endpoint + "/json/version")
        with sync_playwright() as p:
            browser = p.chromium.connect_over_cdp(endpoint, timeout=20000)
            # The debugging port can answer before the window has created its page.
            # Wait through Playwright: it can't notice a new page during time.sleep.
            context = browser.contexts[0]
            page = (
                context.pages[0]
                if context.pages
                else context.wait_for_event("page", timeout=20000)
            )
            page.locator('canvas[data-ready="true"]').wait_for()
            page.get_by_text("Smoke reported near intersection").click()
            page.get_by_text("Verify", exact=True).click()
            page.get_by_placeholder("Search reports").wait_for()
            page.get_by_label("Measure", exact=True).click()
            page.locator(".mapCross").wait_for()
            page.keyboard.press("Enter")
            undo = page.locator(".measure").get_by_role("button", name="Undo")
            page.locator(".measure button:first-of-type:enabled").wait_for()
            page.get_by_role("button", name="Station details").click()
            dialog = page.get_by_role("dialog", name="Station details")
            dialog.wait_for()
            page.keyboard.press("Escape")
            dialog.wait_for(state="hidden")
            undo.click()
            page.locator(".measure button:first-of-type:disabled").wait_for()
            print("Windows WebView2 map, verification, ruler and settings passed")
    finally:
        proc.terminate()
        proc.wait(timeout=15)


def check_bundle(exe):
    """Inspect the extracted executable without opening a physical adapter."""
    from PyInstaller.archive.readers import CArchiveReader

    archive = CArchiveReader(str(exe))
    modules = archive.open_embedded_archive("PYZ.pyz").toc
    required = {
        "meshtastic.serial_interface",
        "meshtastic.tcp_interface",
        "meshtastic.ble_interface",
        "meshtastic.protobuf.mesh_pb2",
        "bleak",
        "testmesh",
    }
    missing = required.difference(modules)
    assert not missing, f"Missing station modules: {sorted(missing)}"
    assert not any(
        name.startswith(("meshtastic.tests", "pytest", "_pytest")) for name in modules
    )
    resources = (
        exe.parent.parent / "Resources"
        if sys.platform == "darwin"
        else exe.parent / "_internal"
    )
    assert not (resources / "meshtastic" / "tests").exists()
    assert any(resources.glob("meshtastic-*.dist-info/licenses/LICENSE.md"))
    print("Radio adapters present and radio library tests excluded")


def main():
    windows = sys.platform == "win32"
    mac = sys.platform == "darwin"
    target = (
        f"macOS-{platform.machine()}.zip"
        if mac
        else ("Windows-x64.zip" if windows else "Linux-x64.tar.gz")
    )
    archive = Path("dist") / ("Decentral-IA-" + target)
    with tempfile.TemporaryDirectory() as temp:
        if mac:
            subprocess.run(["ditto", "-x", "-k", str(archive), temp], check=True)
            app = Path(temp) / "Decentral IA.app"
            subprocess.run(
                ["codesign", "--verify", "--deep", "--strict", str(app)], check=True
            )
            exe = app / "Contents/MacOS/Decentral IA"
        else:
            shutil.unpack_archive(archive, temp)
            exe = (
                Path(temp)
                / "Decentral IA"
                / ("Decentral IA.exe" if windows else "Decentral IA")
            )
        check_bundle(exe)
        port = free_port()
        url = f"http://127.0.0.1:{port}"
        args = [exe, "--demo", "--port", str(port)]
        env = os.environ.copy()
        if windows or mac:
            args.append("--browser")
        else:
            # Capture the normal launcher URL without a desktop session.
            opener = Path(temp) / "xdg-open"
            opener.write_text('#!/bin/sh\necho "$1" > opened-url\n')
            opener.chmod(0o755)
            env["PATH"] = temp + os.pathsep + env["PATH"]
        proc = subprocess.Popen(args, cwd=temp, env=env)
        try:
            state = wait_ready(proc, url + "/api/state")
            assert state["demo"] and not state["radio"] and len(state["entries"]) == 7
            subprocess.run(
                [sys.executable, "tests/ui.py", url], check=True, timeout=150 * SLOW
            )
            if mac:
                subprocess.run(
                    [sys.executable, "tests/mac_webkit.py", str(port)],
                    check=True,
                    timeout=75 * SLOW,
                )
            if not windows and not mac:
                assert (Path(temp) / "opened-url").read_text().strip() == url
        finally:
            proc.terminate()
            proc.wait(timeout=15)
        if windows:
            windows_window(exe)
        mesh_drill([exe], Path(sys.argv[1]).resolve())
        subprocess.run(
            [sys.executable, "tests/identity_ui.py", exe], check=True, timeout=150 * SLOW
        )


if __name__ == "__main__":
    main()
