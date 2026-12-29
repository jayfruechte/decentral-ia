# Decentral IA for iPhone

Puts short reports from a mesh radio onto an offline map. It comes with Des Moines, Iowa and a plain outline of the world, and the [map maker](https://jayfruechte.github.io/decentral-ia/maps/) makes a detailed map of anywhere else. No account, no server, no internet needed.

**Status: early development.** It receives reports and puts clear ones on the map. You can verify or decline them and place pins (other people never see those decisions), send reports and chat, and see what's still waiting to go. Reports can be signed with a key on your phone, and contacts exchanged by QR code (camera scanning is untested). People can add updates to a report, hand over missed reports by AirDrop, and carry a Bitcoin transaction that a wallet has already signed to someone with internet. You can also find hospitals, fire stations and other useful places offline, add maps of anywhere, see known antennas that a public node map lists there, see the mesh radios that share a location, map where your radio hears others, search and filter reports, press and hold the map to keep private notes, and measure a path, area or circle, by tapping or drawing with a finger, see how many reports are inside it, and keep it as a private drawing. You can hand chosen drawings to someone as a signed [map layer](../docs/message-format/shared-layers.md) file, and add theirs to your map. You can sync your decisions and private map with your own desktop station over your Wi-Fi. Chat is never signed, and "Sent to radio" doesn't mean anyone received them. Bluetooth hasn't been tested with a real radio.

> Decentral IA is not an emergency service and does not contact 911 or dispatch. In an emergency, call 911.

## What a report looks like
Anyone on the channel can type one in any Meshtastic client:

- `#FIRE 6th & University garage on fire`
- `#ROAD 41.5868,-93.6250 bridge closed`
- `#POWER HERE` (needs a fresh, exact position from the sender's radio)

The full rules are in [message format](../docs/message-format/README.md).

## Build
You need Xcode 27 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

    cd ios
    xcodegen generate
    open DecentralIA.xcodeproj

No radio? Use the [test mesh](../tools/testmesh/README.md) to connect the iPhone and desktop apps over Wi-Fi. The simulator has no Bluetooth, but it can use the test mesh, or run with `-demo YES` for a scripted radio.

The map is already in the repository. To rebuild it from current OpenStreetMap data, run `tools/map/fetch.sh`, then `python3 tools/map/build.py`, both from the top of the repository. To make a map of anywhere else, use the [map maker](https://jayfruechte.github.io/decentral-ia/maps/) or see [tools/map](../tools/map/README.md).

## License
- The app is under the [GNU GPL, version 3](../LICENSE). You can use, change and share it. If you share a changed version, share its source under the same license.
- The [message format](../docs/message-format) is under [Apache 2.0](../docs/message-format/LICENSE), so any project can implement it.
- Map data is © OpenStreetMap contributors. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Meshtastic® is a registered trademark of Meshtastic LLC. Decentral IA works with Meshtastic radios but is not affiliated with or endorsed by the Meshtastic project.
