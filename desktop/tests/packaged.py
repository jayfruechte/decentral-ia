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

        def start(args):
            proc = subprocess.Popen(args, cwd=mesh.parent, stdin=subprocess.PIPE)
            stack.callback(proc.wait, timeout=15)
            stack.callback(proc.terminate)
            return proc

        simulator = start([sys.executable, "-X", "utf8", mesh, "--this-computer-only"])
        stations = []
        for _ in range(2):
            port = free_port()
            url = f"http://127.0.0.1:{port}/api/"
            proc = start([*command, "--test-mesh", "--browser", "--port", str(port)])
            for _ in range(60):
                state = wait_ready(proc, url + "state")
                assert state["testMesh"] and state["channel"] == 1
                if state["status"] == "Connected":
                    break
                assert simulator.poll() is None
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
            # The debugging port answers before the window has created its page.
            for _ in range(100):
                pages = [pg for context in browser.contexts for pg in context.pages]
                if pages:
                    break
                time.sleep(0.2)
            else:
                raise AssertionError("The window never opened a page")
            page = pages[0]
            page.locator('canvas[data-ready="true"]').wait_for()
            page.get_by_text("Smoke reported near intersection").click()
            page.get_by_text("Verify", exact=True).click()
            page.get_by_placeholder("Search reports").wait_for()
            print("Windows WebView2 map and verification passed")
    finally:
        proc.terminate()
        proc.wait(timeout=15)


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
                [sys.executable, "tests/ui.py", url], check=True, timeout=150
            )
            if mac:
                subprocess.run(
                    [sys.executable, "tests/mac_webkit.py", str(port)],
                    check=True,
                    timeout=75,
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
            [sys.executable, "tests/identity_ui.py", exe], check=True, timeout=150
        )


if __name__ == "__main__":
    main()
