# CLAUDE.md

Decentral IA (iPhone): reports from Meshtastic radios on an offline Des Moines map. Started 2026-12-23. Open source (app GPL-3.0, message format Apache 2.0), so write everything here for strangers to read.

## Build & run
- Run these from `ios/`. The map tools, test mesh and message format are at the top of the repository.
- XcodeGen: `xcodegen generate`. Re-run after adding or removing files, and commit the `.xcodeproj`.
- Build/test: `xcodebuild -project DecentralIA.xcodeproj -scheme DecentralIA -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath <scratch>/dd test`.
- Debug launch args: `-demo YES` (scripted radio with its own database), `-demoReset YES` (clear it first), `-tab reports|radio`, `-demoSearch none|inUse` (what a search finds, after Forget this radio).
- Map: `../tools/map/fetch.sh` downloads OpenStreetMap data (slow public server; keep it to two requests at a time), `../tools/map/build.py` makes the package in about 4 seconds.
- Bluetooth only works on a real iPhone. Without radios, run `../tools/testmesh/testmesh.py` and launch with `-wifi 127.0.0.1` (Debug) or connect on the Radio tab.
- Raise `CURRENT_PROJECT_VERSION` before every TestFlight upload.

## Structure
- `App/Core/`: no UI or Bluetooth, unit-tested. `Protobuf` + `MeshMessages` (radio bytes), `ReportParser` (report or chat?), `DIA1` (signed reports and contact codes; `../docs/message-format/DIA1.md`), `Compose` (text to send, 165-byte limit), `Outbox` (queue rules: rate, stale, public channels), `StreetIndex` (corners), `Inbox` (rules for saving and placing), `Store` (SQLite, schema in `user_version` steps, now 15), `FollowUp` (news about a report already sent), `ReportsFile` (reports handed over as a file), `BitcoinRelay` (signed transactions passing through), `Grouping` (suggests reports that may be one incident), `ReportFilter` (what the map shows, and `Lifetimes` for how long).
- `App/Radio/`: `RadioLink` protocol, `BluetoothRadio`, `NetworkRadio` (Wi-Fi radios and the test mesh; only while the app is open), `DemoRadio` (Debug only; `Sample` also builds test packets).
- `App/Views/`: SwiftUI, and MapLibre in `OfflineMap`.
- `App/Resources/Map/`: copied into the app as a folder. `MapPackage.style()` fills in file paths at launch.

## Decisions (2026-12-22 and 23)
- First release: iPhone only, one private channel, receive/send reports, offline map, verify or decline, chat, QR contacts. Later: Android, desktop station, layers, sync, relay, SOS.
- Target stable firmware 2.7.26. Firmware 2.8 radio signatures show as "Radio-signed" when present.
- Reports are readable text. A signed binary companion message is the current plan, not yet final.
- The signing key stays in the Keychain, this device only. The one exception is an encrypted backup file its owner makes (`../docs/message-format/identity-backup.md`). A revoked key can't be restored. A signature never changes a verdict or a pin.
- A key you replace is marked revoked on this phone too, as on the desktop. It may be in someone else's hands, so nothing it signed goes out afterwards.
- Never use the node number as a person's identity: it changes when a radio moves to 2.8.
- Reports sent from the app carry coordinates or `NOLOC`, never `HERE`.
- Accepted is not verified: no green mark, and it always says Unverified. Nothing expires unless the owner sets a time, and distress messages never do.
- Looking back changes only the map, never the lists. It always shows distress messages, says how many later reports it leaves out, and ends when the map is left.
- Grouping needs the owner's yes, and changes nothing about the reports in it: each keeps its pin, review and source. Distress messages are never grouped. Suggestions: same category, within 250 m and 2 hours.
- "Sent to radio" never reads as delivered or seen. No SOS sending.
- One send per 10 seconds, six a minute. Anything older than 15 minutes is only sent if the person says so.
- No web requests at all. `OfflineOnly` refuses any the map library tries.
- If a street corner exists in several towns, use the one near central Des Moines only when there's exactly one there, and say so on the report. Otherwise it goes to review.
- "Meshtastic" never goes in the app name, icon, repo name or store title.
- A follow-up changes nothing but the report's Updates list: not the pin, the review or the time on the map, even when it says it's over. Without exactly one matching report it stays in the chat. None on distress messages.
- A reports file proves only what's signed. Unsigned reports from one say so, count as no source, and aren't handed on again. What the radio hears replaces the file's copy, never the reverse. Reports from a file never go out by radio.
- Maps: `AddedMap` checks a `.diamap` and copies it into a new file; the map library never opens the original. A corner found only on a map that isn't home goes to review.
- Maps of anywhere come from the website's map maker (`../site/`), opened in the browser. The app itself still makes no web requests.
- Known antennas come only from an added map's `antennas.json`. They're drawn as purple rings, never as radios on this mesh, and a radio this mesh has heard replaces its listing. Never save or send one.
- Coverage: off by default, Bluetooth only, coarse squares, never sent or shared. Blank means no information, never "dead spot".
- Bitcoin: carry transactions a wallet already signed, on private channels, after everything else. No keys, seeds, signing or submitting, ever. Say nothing is paid until someone submits it.
- Source counts are keys and radios, each counted once. Never call them people or confirmations.
- Shared checks: telling the group you checked a report is a separate tap, never automatic, and can be taken back. It changes nothing on anyone else's map and isn't a source. Not for distress messages, weather alerts or your own reports.
- Group roles are labels an organizer signs, shown only to people who chose that organizer. They never lock, hide, verify or warn, and nothing says "not allowed": anyone can send unsigned or make a new key. Not on distress messages. A new channel key ends them all.
- One main channel is written on; others are only listened to, and start off. A follow-up or check goes out on its report's own channel, and nothing is passed from one channel to another.
- No TAK integration.
- The desktop app is in `desktop/`. The apps meet at two points: Meshtastic's own protocol, and `../docs/message-format/examples.json`, which both should pass. Keep iPhone and desktop changes in separate pull requests.
- Before a public release: check GPL-3.0 against App Store terms.

## Milestones
1. A real radio's report on the offline map. Code done; **still needs a test with real radios**, including locked-screen reconnection.
2. Place, verify and decline reports; chat. Code done.
3. Send reports, with a queue. Code done; still needs a real radio, including measuring message sizes and whether its `QueueStatus` answers match.
4. App signatures and QR contacts. Code done; camera scanning, the Keychain and airtime need a real iPhone and radio.
