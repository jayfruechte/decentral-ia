# Desktop and iPhone compatibility

The apps exchange readable radio messages on one channel. They do not need a shared database, cloud account or sync server. Both apps receive and send. The installed phone version may be older than `main`. A simulator check does not establish hardware interoperability.

## Signed reports

Both apps implement [DIA1](../docs/message-format/DIA1.md), and the desktop tests check vectors made by each. On PRIVATE_APP port 256 the signature follows the readable report.

The desktop follows the repeated intersection decision: it pins 6th & University with a note and sends 14th & Grand to review. For a physical phone see [the Wi-Fi drill](README.md#try-an-iphone-on-trusted-wi-fi-without-radios). For a simulator on this Mac use the loopback instructions below.

Windows and Linux CI use the test mesh and examples pinned at `818b06f`. Two desktop processes exchange Unicode reports through that simulator. This checks both directions of desktop TCP, without running Swift. pytest prefers the repository's shared examples over the offline snapshot. Update the pinned checkout in `.github/workflows/desktop.yml` when the mesh or examples change.

## Offline queue and reconnect

The packaged drill stops the loopback simulator while both desktop stations remain open. Both must detect the disconnect. One station queues a signed report offline. After the simulator restarts, the drill checks that both stations reconnect, the original text survives and the sender hands off both text and companion. A separate message sent after both stations reconnect must arrive at the other station.

The first station to reconnect may send before the other is listening. A simulated handoff alone cannot prove reception. This drill covers TCP reconnect while the station is running. It does not cover hardware queue acknowledgments, Bluetooth or phone background operation.

## Shared contract

- Use the iPhone project’s `docs/message-format/examples.json` as the common acceptance fixture. A snapshot of the 13 Apache-2.0 examples and their license lives in `tests/message-format/`. Recheck the authoritative file after any protocol change.
- Compose `#SUPPLIES 41.58638,-93.67435 | Drill · Water pickup`. Send coordinates as latitude then longitude. MapLibre uses the reverse order. Keep the entire outgoing message within 165 UTF-8 bytes. Use `NOLOC` for withheld locations.
- Incoming typed reports accept intersections joined with `&`, `/`, `@`, `+`, `and` or `at`. Prefer explicit direction and suffix matches, collapse nearby junctions within 150 m and disclose selection when only one candidate is within 10 km of central Des Moines. The OSM extracts have different boundaries. Use coordinates for a portable pin.
- Treat HERE as pending until a matching position within 60 seconds and 100 m uncertainty is available. Desktop limits correlation to broadcast positions received on the selected channel, excludes zero coordinates and requires usable timestamps. The phone can also consult a cached node position. Compare these paths on hardware.
- Preserve raw text. Ignore reactions, direct messages and unrelated channels. The node number is temporary transport metadata. Field 22 on the radio packet indicates radio verification. Keep that label separate from report status. An unsigned SOS is an unverified message and cannot summon help.
- DIA1 is still a draft until it has been tried with real radios.

## Repeat the drill on a Mac

From `desktop/`, activate the Python environment described in the [setup guide](README.md). Set `IPHONE` to the iPhone checkout. Use separate terminals for the simulator mesh and desktop station.

```sh
DIA_EXAMPLES="$IPHONE/docs/message-format/examples.json" python -m pytest -q
python "$IPHONE/tools/testmesh/testmesh.py" --this-computer-only
```

Run a debug iPhone build in a dedicated simulator with launch arguments `-wifi 127.0.0.1 -tab reports`. Start the desktop on the same Mac.

```sh
python run.py --test-mesh --browser --port 8172
```

Visit http://127.0.0.1:8172. The test mode uses an in-memory database, channel 1 and the simulator’s published test key. It rejects other channel credentials. The test network is unencrypted. Use fictional reports only.

1. Wait for both connections. In the test mesh terminal, enter messages from the shared examples one per line. Include an unknown category, HERE, NOLOC, ordinary chat and a crossing. Each transmission should have the same classification and placement on both clients.
2. In the desktop composer select Supplies, type `42nd St & Ingersoll Ave`, and enter `Drill · Water pickup`. Check the outgoing coordinate preview, enable radio transmission and submit. The iPhone should show the same description and point. A desktop handoff alone is insufficient evidence.
3. Set `SIM_ID` to the dedicated simulator UUID. Compare the simulated third-party packets by sender and packet ID. This helper reads only the simulator database and the desktop's test endpoint.

```sh
DATA=$(xcrun simctl get_app_container "$SIM_ID" com.jayfruechte.decentralia data)
python tests/compare_simulator.py "$DATA/Library/Application Support/reports.sqlite"
```

For a signed check, create a disposable test identity in Contacts, send a signed report with explicit coordinates and wait for the text and companion to arrive. Keep at least one third-party example in the same drill. Run the comparison again with `--require-signed`. It requires a simulated outgoing signed report and checks the exact text, location, details, public key and observation time against the iPhone’s stored proof. Every signed send must finish and match, even when an earlier send passed. Local-only and canceled reports do not count. To exercise both location modes, include a second signed report with location disabled. Try a Unicode description that fills the signed preview to 165 UTF-8 bytes, then append one ASCII letter and confirm the desktop blocks the 166-byte version. Use a fresh simulator and test workspace to avoid counting earlier runs.

The desktop can also run `python run.py --test-mesh` using its normal launcher. This mode is separate from `--demo`, which has no radio at all. The standalone comparison is for the iPhone preview’s current SQLite schema.

## Follow-ups

Desktop tests pin the Apache-2.0 [follow-up examples at a38518a](https://github.com/jayfruechte/decentral-ia/blob/a38518a/docs/message-format/follow-up-vectors.json) under `tests/message-format`. Run `python -m pytest tests/test_followups.py` to test the text, signatures, alias persistence and eight attachment cases. The two-station drill sends a signed Ended response to the other station’s unsigned report after reconnect.

With an iPhone simulator that supports follow-ups, add a signed update from desktop and repeat `--require-signed`. This checks the iPhone's stored follow-up body and proof. Open the original on the phone to check visual placement separately. An older database has no followups table.

## Remaining checks

Check the reverse direction separately with a signed report composed on iPhone. Exercise real firmware 2.7.26, Bluetooth reconnect with the phone locked, airtime, packet loss and the 2.8 signature flag separately. Neither a passing simulator drill nor an unsigned report establishes that a person received or verified a message.
