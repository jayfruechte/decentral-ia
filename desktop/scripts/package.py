"""Run after npm run build from the desktop directory."""

import sys
import shutil
from pathlib import Path
from PyInstaller.__main__ import run

args = [
    "--noconfirm",
    "--paths",
    "../tools/testmesh",
    "--hidden-import",
    "testmesh",
    "--windowed",
    "--name",
    "Decentral IA",
    "--add-data",
    "web/dist:web/dist",
    "--add-data",
    "data/metro.json.gz:data",
    "--add-data",
    "data/junctions.json.gz:data",
    # radio.py imports each transport directly. Keep all message definitions,
    # but avoid bundling the radio library's test data and unrelated CLI tools.
    "--collect-submodules",
    "meshtastic.protobuf",
    "--exclude-module",
    "meshtastic.tests",
    "--exclude-module",
    "pytest",
    "--exclude-module",
    "_pytest",
    "--copy-metadata",
    "meshtastic",
    "--collect-submodules",
    "bleak",
    "--add-data",
    "LICENSE:.",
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
    import platform, plistlib, subprocess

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
    archive = app.parent / f"Decentral-IA-macOS-{platform.machine()}.zip"
    subprocess.run(
        ["ditto", "-c", "-k", "--keepParent", str(app), str(archive)], check=True
    )
elif sys.platform in ("win32", "linux"):
    windows = sys.platform == "win32"
    target = "Windows" if windows else "Linux"
    bundle = Path("dist/Decentral IA")
    for name in ("README.md", "INTEROP.md", "LICENSE"):
        shutil.copy2(name, bundle)
    shutil.make_archive(
        f"dist/Decentral-IA-{target}-x64",
        "zip" if windows else "gztar",
        root_dir="dist",
        base_dir=bundle.name,
    )
