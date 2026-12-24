"""Run after npm run build from the desktop directory."""

import sys
from PyInstaller.__main__ import run

args = [
    "--noconfirm",
    "--windowed",
    "--name",
    "Decentral IA",
    "--add-data",
    "web/dist:web/dist",
    "--add-data",
    "data/metro.json.gz:data",
    "--add-data",
    "data/junctions.json.gz:data",
    "--collect-all",
    "meshtastic",
    "--copy-metadata",
    "meshtastic",
    "--hidden-import",
    "bleak",
    "--hidden-import",
    "uvicorn.logging",
    "--hidden-import",
    "uvicorn.loops.auto",
    "--hidden-import",
    "uvicorn.protocols.http.auto",
    "--hidden-import",
    "uvicorn.protocols.websockets.auto",
    "--hidden-import",
    "uvicorn.lifespan.on",
]
if sys.platform == "darwin":
    args += ["--osx-bundle-identifier", "org.decentralia.desktop"]
run(args + ["run.py"])
if sys.platform == "darwin":
    import plistlib, subprocess
    from pathlib import Path

    app = Path("dist/Decentral IA.app")
    path = app / "Contents/Info.plist"
    info = plistlib.loads(path.read_bytes())
    info.update(
        NSBluetoothAlwaysUsageDescription="Connect to your local mesh radio.",
        NSBluetoothPeripheralUsageDescription="Connect to your local mesh radio.",
        NSLocalNetworkUsageDescription="Connect to your radio over your local network.",
    )
    path.write_bytes(plistlib.dumps(info))
    subprocess.run(
        ["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True
    )
