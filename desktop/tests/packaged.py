"""Exercise the extracted preview away from the build directory."""

import json
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.request import urlopen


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


def main():
    windows = sys.platform == "win32"
    (archive,) = Path("dist").glob("Decentral-IA-*")
    with tempfile.TemporaryDirectory() as temp:
        shutil.unpack_archive(archive, temp)
        exe = (
            Path(temp)
            / "Decentral IA"
            / ("Decentral IA.exe" if windows else "Decentral IA")
        )
        port = free_port()
        url = f"http://127.0.0.1:{port}"
        proc = subprocess.Popen(
            [exe, "--demo", "--browser", "--port", str(port)], cwd=temp
        )
        try:
            state = wait_ready(proc, url + "/api/state")
            assert state["demo"] and not state["radio"] and len(state["entries"]) == 7
            subprocess.run(
                [sys.executable, "tests/ui.py", url], check=True, timeout=150
            )
        finally:
            proc.terminate()
            proc.wait(timeout=15)


if __name__ == "__main__":
    main()
