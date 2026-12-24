# Decentral IA desktop preview

This is the independent desktop workstream. It interoperates with the iPhone preview through readable channel messages. See [the compatibility checks](INTEROP.md). A Python process serves a bundled React and MapLibre dashboard on loopback, opened in a native window with pywebview. No external map requests are needed. Desktop UI state refreshes every 2.5 seconds.

## Quick start

Use Python 3.12 and Node 24. Run these commands in `desktop/`. On Windows activate with `.venv\Scripts\Activate.ps1`. Windows needs WebView2. On Linux use a WebGL 2 capable browser with `--browser`, or install GTK, PyGObject and WebKitGTK for a native window.

```sh
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
npm --prefix web ci
npm --prefix web run build
python run.py --demo
```

The drill runs entirely in memory and cannot open a radio. Restart it to reset. Launch without arguments for an empty persistent local workspace. Use `--browser --port 8168` to open http://127.0.0.1:8168 manually. The API is local and unauthenticated. Use on a trusted single-user machine only. Do not expose it to the LAN. SQLite files in `~/.decentral-ia/` contain unencrypted reports and chat.

## Try the workflow

1. Select New report, click a point on the map, enter a short description and save. Select the report to verify, decline or move the pin. Restore declined reports from Archive.
2. Try `6th Ave & University Ave`. The local index resolves the downtown intersection. For `6th & University`, both apps select the only crossing within 10 km of central Des Moines and note the alternative. Multiple nearby matches stay in Review. HERE without reliable location evidence also needs review.
3. In Chat, ordinary text stays in chat. Structured commands such as `#ROAD 41.60080,-93.62576 | Drill` become reports. The composer resolves recognized intersections to latitude, longitude before transmission. Leave location blank to send NOLOC. Unresolved locations can be saved locally. This prototype sends unsigned text only. Incoming Radio-signed labels reflect the connected radio’s signature flag and never change the owner’s review decision. It does not implement signed companions, verified contacts, synchronization, collaborative layers or emergency response. It cannot summon help.

## Private radio testing

Only use a dedicated private test channel and clearly identify drills. Choose one configured interface and channel index. Examples follow. Replace the example address with the radio's actual address.

```sh
python run.py --radio usb:/dev/cu.usbmodem123 --channel 1
python run.py --radio usb:COM5 --channel 1
python run.py --radio ble:DEVICE_ADDRESS --channel 1
python run.py --radio tcp:192.168.1.20 --channel 1
```

The adapter requires an enabled channel with a nonzero 16- or 32-byte key. This check alone cannot establish secrecy. Everyone with that key can read the channel. Use a trusted LAN for TCP. Changing a bound channel name or key blocks reuse of the queue. Start with a new `--workspace NAME` after rotation. No device credentials are stored in this repository.

By default saving is local. Check **Queue for radio** explicitly to allow transmission. The worker sends reports before chat with a 10-second gap between normal handoffs. The outbox asks for confirmation after 15 minutes or an uncertain send. Handoff does not prove delivery. Pending items survive restart in the same workspace. Run one instance per workspace. Do not change a radio's channel settings while connected.

Hardware acceptance remains open. With firmware 2.7.26 test each transport, lost connection and reconnection, disabled channel, inbound and outbound Unicode, duplicates and wrong-channel isolation on separate radios. Do not treat node numbers as identities.

## Tests and packaging

```sh
python -m pip install pytest httpx playwright pyinstaller
python -m pytest -q
python -m playwright install chromium
# In another terminal run a fresh demo with --browser --port 8168
python tests/ui.py http://127.0.0.1:8168
python scripts/package.py
```

Build on each target OS. PyInstaller emits a local app bundle on macOS and a directory with an executable on Windows or Linux. The Mac build is ad hoc signed for local development only. Windows and Linux builds need native verification. This is not a signed public distribution.

## Map data and licensing

The bundled street map and intersection index are derived from [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright) under [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Source is the [Geofabrik Iowa extract](https://download.geofabrik.de/north-america/us/iowa.html), replication date 2026-12-23. Rebuild with `python -m pip install osmium==4.4.0` and `python -m scripts.build_map data/iowa.osm.pbf` after placing an Iowa PBF there. The script selects road and landscape features in the metro area. It omits some complex geometries, approximates river widths and is unsuitable for navigation.

Desktop code is GPL-3.0. See [LICENSE](LICENSE). The web client uses MapLibre GL JS, React, Lucide and Inter. The runtime uses FastAPI, Uvicorn, pywebview and the Meshtastic Python library. Review all third-party licenses before redistribution. Meshtastic® is a registered trademark of Meshtastic LLC. This project is not affiliated with or endorsed by Meshtastic.
