"""Check the Mac WebKit renderer against a packaged loopback demo."""

import json
import os
import sys
import time
from concurrent.futures import Future
from urllib.request import urlopen

import webview


def main(port):
    url = f"http://127.0.0.1:{port}"
    with urlopen(url + "/api/state", timeout=5) as response:
        assert json.load(response)["demo"]
    window = webview.create_window(
        "Decentral IA WebKit drill", url, width=1050, height=740, focus=False
    )
    result = Future()

    def wait_for(selector):
        end = time.monotonic() + 15 * int(os.getenv("DRILL_PATIENCE", "1"))
        while time.monotonic() < end:
            if window.run_js(
                f"Boolean(document.querySelector({json.dumps(selector)}))"
            ):
                return
            time.sleep(0.2)
        problem = window.run_js(
            "document.querySelector('.maperror')?.textContent || 'no map error shown'"
        )
        raise AssertionError(f"WebKit did not show {selector} ({problem})")

    def click(selector):
        wait_for(selector)
        window.run_js(f"document.querySelector({json.dumps(selector)}).click()")

    def check():
        try:
            wait_for(".pin")
            # A locked Mac suspends requestAnimationFrame in WebKit. Do not
            # claim a rendered basemap when only the DOM could be exercised.
            visible = window.run_js("document.visibilityState") == "visible"
            # GitHub's virtual Intel Macs never finish drawing here, though Chromium on the
            # same machine does. Whether a real Intel Mac does is NOT known from this drill.
            if os.getenv("DRILL_SKIP_WEBKIT_MAP") == "1":
                print("WebKit basemap NOT CHECKED: DRILL_SKIP_WEBKIT_MAP is set")
                visible = False
            if visible:
                wait_for('canvas[data-ready="true"]')
            elif os.getenv("DRILL_SKIP_WEBKIT_MAP") != "1":
                print("WebKit basemap check skipped while the window is hidden")
            click('[aria-label="Look back"]')
            wait_for(".timeline")
            click('[aria-label="Stop looking back"]')
            # A focused ruler accepts Enter. Opening settings must not discard it.
            click('[aria-label="Measure"]')
            wait_for(".measure button:first-of-type:disabled")
            if visible:
                wait_for(".mapCross")
                window.run_js(
                    """document.activeElement.dispatchEvent(
                        new KeyboardEvent("keydown", {key:"Enter",bubbles:true})
                    )"""
                )
                wait_for(".measure button:first-of-type:enabled")
            click('[aria-label="Station details"]')
            wait_for("dialog.dialog:modal")
            click(".stationHeading button")
            wait_for("dialog.dialog:not([open])")
            if visible:
                click(".measure button:first-of-type:enabled")
                wait_for(".measure button:first-of-type:disabled")
            click('[aria-label="Stop measuring"]')
            click(".privateToggle")
            wait_for(".privatePanel")
            assert not window.run_js("Boolean(document.querySelector('.maperror'))")
            result.set_result(visible)
        except Exception as exc:
            result.set_exception(exc)
        finally:
            window.destroy()

    webview.start(check)
    if result.result(timeout=2):
        print("WebKit offline map rendered and Enter placed a measurement point")
    print("Mac WebKit pins, timeline, station dialog and private panel passed")


if __name__ == "__main__":
    main(int(sys.argv[1]))
