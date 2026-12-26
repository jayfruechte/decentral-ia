import argparse
import hashlib
import os
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

import uvicorn

from station.api import make_app


def main():
    p = argparse.ArgumentParser(description="Decentral IA desktop")
    group = p.add_mutually_exclusive_group()
    group.add_argument(
        "--demo", action="store_true", help="Simulated data, never transmits"
    )
    group.add_argument(
        "--test-mesh",
        action="store_true",
        help="iPhone simulator drill via loopback on channel 1",
    )
    group.add_argument(
        "--phone-drill",
        nargs="?",
        const="auto",
        metavar="PRIVATE_IP",
        help="Host an unencrypted temporary test mesh for a phone on trusted Wi-Fi",
    )
    group.add_argument("--radio", help="usb:/dev/... or ble:address or tcp:hostname")
    p.add_argument("--channel", type=int, choices=range(8), default=0)
    p.add_argument(
        "--browser", action="store_true", help="Run a local HTTP server only"
    )
    p.add_argument(
        "--workspace",
        default="default",
        help="Separate local database, e.g. after channel rotation",
    )
    p.add_argument("--port", type=int, default=0)
    p.add_argument(
        "--test-mesh-port",
        type=int,
        help="Loopback port for an isolated --test-mesh session",
    )
    args = p.parse_args()
    if args.test_mesh_port is not None and (
        not args.test_mesh or not 1 <= args.test_mesh_port <= 65535
    ):
        p.error("--test-mesh-port needs --test-mesh and a port from 1 to 65535")
    drill = None
    if args.phone_drill:
        from station.drill import PhoneDrill

        drill = PhoneDrill(args.phone_drill)
        args.test_mesh = True
    root = Path.home() / ".decentral-ia"
    if not args.demo and not args.test_mesh:
        root.mkdir(mode=0o700, exist_ok=True)
    name = hashlib.sha256(
        f"{args.workspace}/{args.radio}/{args.channel}".encode()
    ).hexdigest()[:16]
    app = make_app(
        root / (name + ".sqlite"),
        args.radio,
        args.channel,
        args.demo,
        args.test_mesh,
        drill,
        mesh_port=args.test_mesh_port,
    )
    sock = socket.socket()
    sock.bind(("127.0.0.1", args.port))
    url = f"http://127.0.0.1:{sock.getsockname()[1]}"
    if sys.stdout is None:
        # Windowed Windows builds have no console, including for radio library logs.
        sys.stdout = sys.stderr = open(os.devnull, "w", encoding="utf-8")
    print(url, flush=True)
    server = uvicorn.Server(uvicorn.Config(app, log_config=None, access_log=False))
    if args.browser:
        server.run(sockets=[sock])
        return

    t = threading.Thread(target=server.run, kwargs={"sockets": [sock]}, daemon=True)
    t.start()
    while not server.started:
        if not t.is_alive():
            raise SystemExit("Cannot start station")
        time.sleep(0.02)
    if sys.platform.startswith("linux"):
        # System browsers support WebGL 2 without bundling a distro-specific GTK stack.
        try:
            # Keep the station's library paths intact for radio adapter imports.
            env = os.environ.copy()
            if getattr(sys, "frozen", False):
                env.pop("LD_LIBRARY_PATH", None)
                if "LD_LIBRARY_PATH_ORIG" in env:
                    env["LD_LIBRARY_PATH"] = env["LD_LIBRARY_PATH_ORIG"]
            try:
                subprocess.Popen(["xdg-open", url], env=env)
            except OSError:
                print(f"Open {url} in a WebGL 2 browser.", flush=True)
            while t.is_alive():
                t.join(0.5)
        except KeyboardInterrupt:
            pass
        finally:
            server.should_exit = True
            t.join(3)
        return

    import webview

    webview.settings["ALLOW_DOWNLOADS"] = True
    webview.create_window(
        "Decentral IA", url, width=1400, height=890, min_size=(960, 650)
    )
    webview.start()
    server.should_exit = True
    t.join(3)


if __name__ == "__main__":
    main()
