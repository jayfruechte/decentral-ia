# Decentral IA desktop preview

This is the independent desktop workstream. It interoperates with the iPhone preview through readable channel messages. See [the compatibility checks](INTEROP.md). A Python process serves a bundled React and MapLibre dashboard on loopback, opened in a native window on Windows and macOS or the default browser on Linux. No external map requests are needed. Desktop UI state refreshes every 2.5 seconds.

## Run a packaged preview

Open [Desktop previews on GitHub Actions](https://github.com/jayfruechte/decentral-ia/actions/workflows/desktop.yml?query=branch%3Amain), choose a successful run from `main` and download the artifact for your OS while signed in. Artifacts expire after 14 days. Extract the outer GitHub ZIP first. These are unsigned development builds. Only run an archive from a commit you trust.

**macOS local build** — Build on your Mac using the steps below. The ZIP in `dist/` is named for the build architecture. Extract it with Archive Utility and run `open -n "Decentral IA.app" --args --demo` from its folder. This is a local ad hoc build without Apple notarization. GitHub Actions currently packages Windows and Linux.

**Windows x64** — Extract `Decentral-IA-Windows-x64.zip` into a short path. Keep the whole directory together, including `_internal`. Use the Microsoft Edge WebView2 Runtime. In PowerShell from the extracted directory, try the isolated demo first.

```powershell
& '.\Decentral IA.exe' --demo
```

Double-click the executable for a persistent local workspace. Exit by closing the window. To connect a radio, replace `python run.py` in the examples below with `& '.\Decentral IA.exe'`.

**Linux x64** — The package targets Ubuntu 24.04 with a desktop session and a WebGL 2 browser. Extract the tarball with permissions intact, then run from a terminal.

```sh
tar -xzf Decentral-IA-Linux-x64.tar.gz
cd 'Decentral IA'
./'Decentral IA' --demo
```

The service opens the system browser. If no tab appears, open the printed loopback URL. Keep the terminal open and press Ctrl+C there to stop the station. Closing a tab alone leaves it running. For a physical radio, try `./'Decentral IA' --radio usb:/dev/ttyACM0 --channel 1` after confirming your serial device path and user permissions. Bluetooth requires a working BlueZ service and adapter.

## Run from source

Use Python 3.12 and Node 24. Run these commands in `desktop/`. On Windows create the environment with `py -3.12 -m venv .venv` and activate with `.venv\Scripts\Activate.ps1`. Linux uses the browser without a Python GTK dependency.

```sh
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
npm --prefix web ci
npm --prefix web run build
python run.py --demo
```

The drill runs entirely in memory and cannot open a radio. Restart it to reset. Launch without arguments for an empty persistent local workspace. Use `--browser --port 8168` to open http://127.0.0.1:8168 manually. The API is local and unauthenticated. Use on a trusted single-user machine only. Do not expose it to the LAN. SQLite files in `~/.decentral-ia/` contain unencrypted reports and chat.

## Run with Docker (Linux)

For a computer that stays on, such as a home server or a Raspberry Pi. In `desktop/`:

1. Open `compose.yaml` and set your radio and channel. `ls /dev/ttyACM* /dev/ttyUSB*` shows a radio on a USB cable. For one on your network, use `tcp:` and its address, and remove the `devices` lines.
2. Run `docker compose up -d --build`.
3. Open http://localhost:8080 on that computer. From another one, make a private tunnel first: `ssh -L 8080:localhost:8080 you@that-computer`.

The page answers only on that computer, on purpose: it has no password. Reports and your signing key stay in the `reports` volume. The key is encrypted; the reports aren't. `docker compose down -v` **deletes them**; leave off `-v` to keep them.

* **Changing the radio or channel starts a new, empty workspace,** as it does without Docker. Changing back brings the old one back.
* **Bluetooth radios don't work this way.** Use USB or the network.
* **Mac and Windows:** use the desktop app instead. Docker there can't reach a USB radio.

This hasn't been tried with a real radio or weather receiver.

## Try the workflow

1. Select New report, click a point on the map, enter a short description and save. Select the report to verify, decline or move the pin. Restore declined reports from Archive.
2. Try `6th Ave & University Ave`. The local index resolves the downtown intersection. For `6th & University`, both apps select the only crossing within 10 km of central Des Moines and note the alternative. Multiple nearby matches stay in Review. HERE without reliable location evidence also needs review.
3. In Chat, ordinary text stays in chat. Structured commands such as `#ROAD 41.60080,-93.62576 | Drill` become reports. The composer resolves recognized intersections to latitude, longitude before transmission. Leave location blank to send NOLOC. Unresolved locations can be saved locally. Use New report for signing. Chat sends unsigned text. Incoming Radio-signed labels reflect the connected radio’s signature flag and never change the owner’s review decision. It does not implement synchronization, collaborative layers or emergency response. It cannot summon help.

## Try an iPhone on trusted Wi-Fi without radios

Start the station with `--phone-drill` on a trusted network. This explicitly opens an unencrypted simulator on the selected private IPv4 address, TCP 4403. Anyone who can reach it can read and inject traffic. Use fictional messages and disposable contacts only. The dashboard stays on loopback. No Bluetooth pairing is involved. Bluetooth mode requires a radio.

- macOS – `open -n "Decentral IA.app" --args --phone-drill`
- Windows PowerShell – `& '.\Decentral IA.exe' --phone-drill`
- Linux – `./'Decentral IA' --phone-drill`
- From source – `python run.py --phone-drill`

If the station picks the wrong adapter, supply your computer's private Wi-Fi IPv4 address after the flag. On iPhone, allow Local Network access and open Radio → Wi-Fi. Enter the address shown in the desktop footer, tap Connect and select Test Mesh on channel 1. Keep the app open. The count shows remote clients that completed setup. The station accepts up to eight remote connections including those still connecting, and reserves a separate connection for itself. A connection does not guarantee receipt.

In New report choose Info, click a map point, enter “Wi-Fi drill only”, check Queue for radio and send. Check the phone for the same point. Older iPhone builds can read the text but may show the trailing ID and label it Unsigned. Disconnect the phone and exit the desktop station to stop hosting. The desktop drill database disappears on exit. The phone may retain received messages.

## Private map notes and saved lines

Open **Private map → Add note**, click a point, enter the text and save. Open a gold note marker to edit it. Use **Draw** or the ruler to trace a path, undo points and save a named line. The menu in the drawing bar switches between points, **Freehand** (drag to draw; end where you began to make an area) and **Circle** (drag from the center out, or click the center and then the edge). Saved lines appear as purple dashes. After three points, choose **Close shape** to shade an area and see its approximate size, perimeter and count of mapped reports inside. Undo takes back the last point or the whole stroke, and reopens a closed shape. Crossed sides give no size or count. **Save area** keeps a closed line in the same private workspace. Select a saved item in Private map to find, rename or delete it. The eye button hides notes, lines and areas for the current view.

**Keyboard placement** works when adding a note, measuring, or setting a report location. Focus the map and move with the arrow keys. A crosshair and coordinates show the center. Enter adds a measurement point, places a private note, or sets the location in a new report. In location review, Enter saves the correction immediately. Use Tab to leave the map.

If another window edits or deletes the same private item first, the station keeps your draft open. Choose **Save as copy** to keep your version separately, or close the editor to discard it. This protection only applies to windows using the same local station.

Starting or placing a report pauses your private draft. Return to the map to resume editing or measuring. Unsaved work stays in memory only and disappears on reload or exit. Save it before closing the station.

These items stay in a separate table in the local workspace. They never become reports or enter the radio queue. Private means local to this station. Anyone with access to the workspace database can read them. Demo and drill modes clear them on exit. Distances are approximate measurements between points, not driving directions.

## Local incident decisions

Open a report to **Accept without verifying**. The status reads **Accepted · Unverified**. Only Verify adds a check mark. Back to pending clears the acceptance. None of these decisions changes the source signature or sends a packet.

Expiry starts off. Open **Station details → Report expiry** to set a duration for all ordinary reports or for one category. A category can explicitly stay until declined. Defaults count from receipt. Open the expiry line on an individual report to override both defaults with a duration from now. Expired reports leave the map and appear in **Expired**. To bring one back, change its deadline. Filtered reports have their own **History** list.

**Same incident?** compares the oldest active, located report in each group. Suggestions require matching categories (or matching unknown tags), at most 250 meters and at most two hours. Choose **Group them** or **Not the same**. You can also group other active pins manually. Groups preserve individual reports, pins, decisions, signatures and expiry. Removing a member prevents suggesting it again with those members. Distress messages never expire or participate in groups.

**Group sources** counts your own reports once, distinct contact and other signing keys, and remaining radios without app signatures. When a signature arrives, the same radio no longer counts separately. Revoked keys and reports with no identifiable sender are listed as excluded. Radio numbers only help deduplicate within this group. A source count cannot tell you how many people witnessed an event. Grouping never verifies a report.

## Radio coverage

Choose **Coverage** to view local reception. Demo mode supplies 24 fictional squares. Recording starts off every time the station starts and works only with a local USB or Bluetooth radio on the configured private channel. TCP, Wi-Fi drills and the test mesh cannot record. Use **Stop recording** before moving a fixed station. Hiding coverage does not stop recording.

* For a fixed receiver, pan until the radio is at the map center, open Coverage, check the displayed coordinates and select **Record at map center**. Only the coarse cell is retained. Recenter and start again if the receiver moves.
* For a moving receiver, use **Record using radio GPS**. The station needs a fresh position in the attached radio’s own node record, at most 15 seconds old. It never uses a sender’s location. No location request or position broadcast is sent. Some radios do not supply frequent enough local fixes. Recording can pause even while messages continue arriving.
* **Show coverage** displays saved squares. **See coverage** fits them into view. Each square is about 900 feet across here. Green is strong (at least −7 dB), amber fair (at least −15 dB), red weak, and purple means only relayed or unknown-hop packets. Signal is averaged over direct receptions with progressively less weight for older samples. Direct and relayed counts each stop at 99.
* The coverage table keeps only grid indices, counts, direct signal and last local calendar day. It can reveal areas visited. **Delete coverage** stops recording and removes the squares from this workspace. It leaves messages and reports alone. Regular received messages still have their usual metadata.

This is a record of reception, not a prediction. A blank area has no samples. Hearing a station does not establish that it can hear you. Real radio GPS and reception quality still need field testing.

## Maps of anywhere

The station comes with Des Moines and a plain outline of the world. For streets anywhere else:

1. Open the [map maker](https://jayfruechte.github.io/decentral-ia/maps/) on any device with internet. Pick a box and download the `.diamap` file.
2. In the station, choose **Maps → Add or replace a .diamap file**. From then on it works offline.
3. Choose **Set home** if that's where you are, so street corners mean that town.

Pins, notes and lines can go anywhere on Earth, with or without a detailed map there. Weather alerts cover Iowa only for now. Ready-made [Story and Linn County files](maps/README.md) are here too.

### Known antennas

A map file can also carry radios that a public node map listed there when the file was made. They show as purple rings, apart from the radios on your own mesh, and **Antennas** lists the closest ones with their source and date. A thick ring is set up to pass messages along. Being listed doesn't mean a radio is on, in range or on your channel. When your own radio knows the same one, only what your radio says is shown. 

To see them everywhere at once, choose **Antennas → Get the public list**. That downloads the whole list from meshmap.net, once, only when you ask, and keeps it in this workspace. The site sees that your computer asked, but not where you're looking. Trackers and hidden radios are left out.

## Shared layers

A layer is a set of notes, lines and areas handed to someone as a `.dialayer` file, by AirDrop, cable or memory card. It never goes by radio. Choose **Layers** beside **Private map**.

**To share:** choose **Share some of my map**, name the layer and pick what goes in it. Nothing is picked for you, and everything else stays private. Layers are signed, so unlock your identity in Contacts first. The file isn't encrypted. Anyone who has it can read it, pass it on and see your public key, and you can't take it back. Later changes to your drawings reach nobody until you choose **Update** and save a new file.

**To open one:** choose the file, look at what's in it and who signed it, then **Add to my map**. A maker is named only if they're in your Contacts. A newer version replaces the old one, and an older one changes nothing. Shared drawings are solid orange, and yours are dashed purple. You can hide or remove a layer, but not edit it.

The signature shows the file wasn't changed. It doesn't show that what's in it is true. Shared layers stay out of your private map, sync, reports and counts. See the [format](../docs/message-format/shared-layers.md).

## Group roles

An organizer can say what each contact does: sends reports, adds follow-ups or checks reports. Open **Contacts**, find **Group roles** and choose the organizer of this channel. It starts as Nobody.

* **If it's someone else,** their roles show beside what those people sign, such as "Ann chose them to send reports".
* **If it's you,** unlock signing and give each contact a role. It goes out by radio after all messages. Nobody confirms getting it, so use **Send again** when someone joins or was out of range.

Roles are labels, not locks. Everyone with the channel key can still read and send everything. A role never verifies, hides or moves a report. To remove someone, change the channel key. See the [format](../docs/message-format/member-roles.md).

## Radio antennas

The map shows where radios on your mesh say they are, including your own. They're on by default. Choose **Antennas** to list them or turn them off.

* A solid marker is an exact location. A dashed one is approximate, or the radio doesn't say how exact it is. Most radios share only roughly where they are. Open one and choose **Show on map** to see how far off it could be.
* Right after connecting, most say "doesn't say how exact". The radio's saved list leaves that out until each one shares its location again.
* A faded marker is over a day old, or has no usable time.
* Radios at the same spot share one marker. Click it for a list.
* A radio without GPS needs a fixed position set in the Meshtastic app before anyone sees it.

Markers hide while you draw, place something or look back. They come from the attached radio's own list. They aren't reports, and they're never saved, synced, put in a file or sent. They also don't change how `HERE` reports are placed.

## Useful places

Choose **Places** at the top left of the offline map. Search by name or address, or select categories to show blue square markers. The list shows up to 25 matches nearest the map center when the list opened. Open a result for coordinates and any listed contact details. **Show on map** centers the map. **Hide all** removes the markers. Markers pause during placement and measurement. Listings do not create incidents, report availability or confirm that a location is staffed.

The bundled [places data](web/src/useful.json) comes from [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright) under [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). The December 25, 2026 [iPhone export](https://github.com/jayfruechte/decentral-ia/blob/a739ce7/ios/App/Resources/Map/useful.json) contains 235 entries. The desktop map covers 220 of them. To refresh from a local export, run `python scripts/import_places.py /path/to/useful.json` in desktop, then rebuild the web app.

## Report follow-ups

Open a report and choose **Add follow-up**. Choose **Update** for more information or **Ended** to say you think the incident is over. Review the text and byte count. Unlock Contacts first to sign. Saving stays local unless you select **Queue for radio**. A report needs a signed ID or a known transmission number for someone to reference it. Demo reports have simulated packet numbers.

A standard client can send `Update ROAD @!da5a1234-9f8e7d6c | One lane open` using a report’s actual radio and packet numbers. Older clients see chat. On desktop, a unique match appears under the original report. Missing or ambiguous matches stay in Chat. New reports and signatures can change where an update belongs. Search in Reports includes attached text.

An update cannot move a pin, add a source, verify a report or close it. A matching signer means the keys match. Check the contact separately. Coordinates in a follow-up are plain text.

## Filters, history and chat location

**Look back** is the clock button on the map. Scrub or play the last hour, six hours, day or week. A pin appears when the station heard the report and disappears after its expiry. The time range stays fixed while you explore. The amber bar counts later mapped reports, including new arrivals. Distress pins remain visible. Lists, filters, reviews, corrected positions and private drawings reflect current information. Choose **Return to live** to see the latest map. Switching tabs or leaving the window also ends playback. No extra history is stored.

**Search reports** matches every word in any order across the category, message, location text, contact callsign and local review note. For example, `bridge closure` finds a road closure near a bridge. Use Back to return to the same search, or Escape in the search box to clear it. Search stays on the desktop.

Filters in Reports limit what the map and feed show by age, category, or signatures from you and your contacts. Anything left out is under History, and distress messages are always shown. You can also keep only reports within a distance of the middle of the map, and measure with the ruler button. Filter choices last until the station closes. In Chat you can add an intersection or coordinates to a message.

## Signing and QR contacts

Open Contacts, choose a callsign and a unique passphrase of at least 12 characters. In a persistent workspace the desktop saves a passphrase-encrypted Ed25519 private key in SQLite. Contacts and reports remain readable on disk. The key starts locked after restart. Losing the passphrase means losing signing access. Identities and contacts are local to the workspace, including its radio and channel. Demo and test modes use temporary identities.

Exchange the public QR image or contact text. Choose a photo or paste the text in Contacts. Compare the full public key directly with the person before confirming. Revoke a lost key locally and confirm a replacement separately. Revocation does not change the channel key or recall received traffic.

While unlocked, New report and Add follow-up sign automatically. A signed report reserves 38 of 165 UTF-8 bytes for its ID. The station sends readable text first, then a 152-byte companion. Locking stops new signatures. Previously queued packets remain queued. A missing companion leaves the text usable. App-signed indicates a matching signature, including for unknown or revoked keys. It never changes a map owner's decision. Signatures do not prevent replay. Both apps follow the [DIA1 format](../docs/message-format/DIA1.md). Signing between them has been checked on the test mesh, not with real radios.

To replace a lost signing key, lock signing, select **Replace lost key**, and type **REPLACE** with a fresh passphrase. This permanently replaces the local key and cancels pending messages signed by it. It cannot recall earlier packets or revoke trust on other devices. Ask contacts to revoke the old key and confirm the new QR independently. Rotate any compromised channel key separately.

In **Station details**, choose the maximum age and uncertainty for HERE reports. Defaults are 60 seconds and 100 meters. Changes affect subsequent placement checks, including cached positions. Existing pins remain in place.

## Encrypted identity files

In a persistent workspace, go to **Contacts → Back up identity**. Enter your station passphrase and a separate backup passphrase twice. Encrypt and save the `.diakey` file, then keep the backup passphrase separately. Anyone with both can sign as you. Neither passphrase can be recovered. Only the signing key and callsign are included. Reports, contacts, chats and radio settings stay on the original device.

To test the file workflow with disposable identities, run `python tests/identity_ui.py` from `desktop/` after the web build and Playwright setup. It uses a temporary home and no radios. The drill draws a private note, line and area before exporting an identity. It restores the identity in another workspace, restarts both stations and checks that the drawings and exact coordinates stayed only in the original workspace. Packaged browser tests repeat this check after extraction. These browser checks do not exercise native save dialogs.

To restore, lock signing and choose **Restore from file**. Select the file, enter the backup passphrase and compare the complete public key with the original. Choose a new station passphrase and type RESTORE. If another identity exists, this permanently retires that key locally and cancels its pending sends. This cannot revoke it on another station. Revoked keys cannot be restored here. If a device is missing or stolen, replace its key instead and notify peers separately.

Uses the [DIABACK1 proposal](https://github.com/jayfruechte/decentral-ia/pull/29). File exchange is disabled in demo and simulated radio modes. Use a trusted single-user computer. In a native window that cannot save downloads, use the local browser mode with the same workspace and radio arguments after closing the native instance.

## Private radio testing

Only use a dedicated private test channel and clearly identify drills. Choose one configured interface and channel index. Examples follow. Replace the example address with the radio's actual address.

```sh
python run.py --radio usb:/dev/cu.usbmodem123 --channel 1
python run.py --radio usb:COM5 --channel 1
python run.py --radio ble:DEVICE_ADDRESS --channel 1
python run.py --radio tcp:192.168.1.20 --channel 1
```

The adapter requires an enabled channel with a nonzero 16- or 32-byte key. This check alone cannot establish secrecy. Everyone with that key can read the channel. Use a trusted LAN for TCP. Changing a bound channel name or key blocks reuse of the queue. Start with a new `--workspace NAME` after rotation. No device credentials are stored in this repository.

On a physical radio, **Handed to radio** requires an accepting QueueStatus for the same packet ID. **Refused** means the radio rejected it. **Uncertain** means no matching answer arrived within eight seconds after sending, the connection dropped or the send failed. A matching late reply on the same connection can settle an uncertain packet until it is canceled or sent again. Check for duplicates before confirming a retry. A full queue displays Radio busy. After 30 seconds without a fresh status, the station treats capacity as unknown and allows a new send, still requiring an answer. Report text must be accepted before its signed companion is queued. The test mesh has no queue feedback and shows **Simulated**.

By default saving is local. Check **Queue for radio** explicitly to allow transmission. The worker sends report text before companion signatures, then chat with a 10-second gap between normal handoffs. The outbox asks for confirmation after 15 minutes or an uncertain send. Handoff does not prove delivery. Pending items survive restart in the same workspace. Run one instance per workspace. Do not change a radio's channel settings while connected.

Hardware acceptance remains open. With firmware 2.7.26 test each transport, lost connection and reconnection, disabled channel, inbound and outbound Unicode, duplicates and wrong-channel isolation on separate radios. Do not treat node numbers as identities.

## Your categories

Choose **Your categories** in a new report or in Station details to name what matters to your group, such as a community garden. Each one has a name, a tag, an icon and a color, and you can have up to 12.

- The tag is what goes over the radio: `#GARDEN 41.60000,-93.62500 | hose is broken`. Anyone without your category still gets the report, shown as `#GARDEN`.
- **Show the code** gives a QR code and text for your group. It's never sent by radio and holds nothing about you. Reading a code shows what's in it first, and keeps your version of a tag unless you choose to replace it.
- Filters and report expiry work for each one. Deleting a category keeps its reports.

See the [shared format](../docs/message-format/custom-categories.md).

## Sync with your iPhone

Station details, **Sync with your iPhone**, copies your reviews, moved pins, time on the map, private notes, lines and areas between this computer and your own iPhone. The iPhone starts each sync and asks you about any review you changed differently on both.

1. Put both on the same Wi-Fi. Choose **Turn on sync**, then **Show a code for your iPhone**. macOS or Windows may ask whether to allow incoming connections.
2. On the iPhone, open the Radio tab, **Sync with your desktop**, and scan the code. It works once, for 5 minutes.

Later syncs need only sync turned on here. If the computer's Wi-Fi address changes, show a new code. Nothing is lost by pairing again.

The connection is encrypted and separate from the dashboard, which stays on this computer. It's off until you turn it on, and again after you close the app. Keys, contacts, chat, groups, filters and Bitcoin transactions are never copied. A station started with another radio, channel or workspace has its own notes, and sync combines them instead of deleting anything. See the [shared format](../docs/message-format/sync.md).

## Bitcoin transactions

Choose the **₿** button to pass along a transaction someone's wallet has **already signed**, from a person without internet to one who has it. The station never asks for, makes or holds a key, never signs or changes a transaction, and never submits one. Nothing is paid until a person submits it.

**To send:** copy the signed transaction from your wallet as hex, paste it, pick the network and choose **Check it**. Compare the transaction ID, amounts and addresses with your wallet, then **Send by radio**. It goes out in up to 16 parts, after any reports, signatures and chat. Everyone on the channel can see it, submit it and link it to your radio, and you can't take it back.

**To submit one you received:** open it, choose **Copy the transaction**, and paste it into a wallet or node that can broadcast a raw transaction. Then tell the sender in chat, because their app can't know. If parts are missing, the list says which, and the sender can send just those again.

The station checks that a transaction is complete, not whether its signatures are valid, its coins are unspent or its fee is enough. Unfinished transfers are dropped after 24 hours. See the [shared format](../docs/message-format/bitcoin-relay.md). Not yet tried with real radios.

## Weather radio (experimental)
A USB radio receiver on this computer can hear NOAA Weather Radio, decode its alerts, outline the counties on the map and pass the alerts to your mesh. It needs no internet. **It can miss alerts. Keep a real weather radio and your phone's emergency alerts on.**

Open **Weather** above the map. Listening and sending are both off until you turn them on. You choose the counties and the kinds of alerts. Tests are never sent. An alert goes ahead of other waiting messages, is sent once, and is never sent after it ends. Outlines cover whole counties, not a storm's path, unless you turn on **Get storm outlines from weather.gov**. That asks the National Weather Service about all of Iowa once a minute. Alerts found only online are shown and never sent. Plymouth County has no outline yet.

It needs `rtl_fm` and `multimon-ng`, which are easy to install on a Raspberry Pi: see [the Raspberry Pi guide](../docs/raspberry-pi.md). The Windows app can't listen, but it shows alerts others pass along.

To practice, use `--test-mesh` and post a made-up header to `/api/weather/drill`. It's marked `DRILL`, and refused when a real radio could send it. Format: [weather-alerts.md](../docs/message-format/weather-alerts.md).

## Tests and packaging

```sh
python -m pip install pytest httpx playwright pyinstaller
python -m pytest -q
npm --prefix web test  # Geometry, timeline and search tests with Node 24
python -m playwright install chromium
# In another terminal run a fresh demo with --browser --port 8168
python tests/ui.py http://127.0.0.1:8168
python scripts/package.py
```

Station details shows the version, build time and commit of a packaged app. The icon comes from `scripts/make-icon.swift`.

Build on each target OS. PyInstaller emits a local app bundle on macOS and a directory with an executable on Windows or Linux. The Mac build is ad hoc signed for local development only. The macOS and Windows ZIPs and Linux tarball are in `dist/`. The packaging test runs the demo from an extracted archive, exercises the map and review UI in Chromium, checks the Windows WebView2 window on Windows, and exchanges two reports through the iPhone team's simulated mesh. On macOS it verifies the extracted bundle signature and runs Chromium and a separate WebKit window against the bundled executable. WebKit checks report pins, Look back, Station details and the private panel. When visible, it checks map rendering and simulates Enter on the focused ruler. The Windows window test places a ruler point, opens Station details, presses Escape and undoes the point. Run with the screen unlocked for that check. The two stations also check that a private note and area stay on the originating station. To repeat it from a clean build, run `python tests/packaged.py ../tools/testmesh/testmesh.py` with the path adjusted to the iPhone checkout. The packaging drill picks a separate loopback port for its simulator and leaves port 4403 available for the iPhone. These tests do not exercise real USB or Bluetooth devices.

## Map data and licensing

The bundled street map and intersection index are derived from [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright) under [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Source is the [Geofabrik Iowa extract](https://download.geofabrik.de/north-america/us/iowa.html), replication date 2026-12-23. Rebuild with `python -m pip install osmium==4.4.0` and `python -m scripts.build_map data/iowa.osm.pbf` after placing an Iowa PBF there. The script selects road and landscape features in the metro area. It omits some complex geometries, approximates river widths and is unsuitable for navigation.

Desktop code is GPL-3.0. See [LICENSE](LICENSE). The web client uses MapLibre GL JS, React, Lucide and Inter. The runtime uses FastAPI, Uvicorn, pywebview and the Meshtastic Python library. Review all third-party licenses before redistribution. Meshtastic® is a registered trademark of Meshtastic LLC. This project is not affiliated with or endorsed by Meshtastic.

### Catch up by file

Open **Share**, choose a time window and prepare a `.diareports` download.
Anyone with this unencrypted file can read the original reports, locations
and follow-ups. Chat, declined reports, personal edits and unsigned imports
stay out. Use the browser interface for downloads if your native shell blocks them.

Open the matching channel workspace on the receiving computer. Choose the
file under **Share**, review the counts and confirm. The channel name and
packet metadata are claims. Desktop checks the original signatures, queues
HERE for review and never transmits imports. A later radio copy takes precedence.
See the [shared format](../docs/message-format/reports-file.md).
