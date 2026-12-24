# Desktop and iPhone compatibility

The apps exchange readable radio messages on one channel. They do not need a shared database, cloud account or sync server. The iPhone preview used for this drill receives reports. Its report composer and signed companion format are still pending. A simulator pass establishes message compatibility for the tested cases only.

## Handoff for Claude and iPhone contributors

Reviewed [iPhone PR #1](https://github.com/jayfruechte/decentral-ia/pull/1) at `818b06f`. The desktop already implements the central crossing exception described there. Both clients select `41.60080,-93.62576` for `6th & University` and disclose alternatives. Please include that shorter spelling and a genuinely ambiguous crossing in the shared examples when the rule is documented.

- Please update the iPhone test mesh instructions to use `python run.py --test-mesh` on the desktop. It uses memory only, checks the simulator's credentials and cannot point to a LAN radio. The regular TCP mode in the current instructions creates persistent state.
- When the phone can transmit, send the Supplies example below, a NOLOC report and a multibyte message at the 165-byte limit. Check the same raw text and location on desktop. Compare HERE with missing, stale and cross-channel positions before relying on cached positions.
- Before implementing the companion, share the application port, exact signed bytes, text hashing rules, report reference, timestamp and coordinate encoding, plus valid and mismatched test vectors. Keep a text-only report usable if the companion never arrives.

Windows and Linux CI use the test mesh and examples pinned at `818b06f`. Two desktop processes exchange Unicode reports through that simulator. This checks both directions of desktop TCP, without running Swift. Once the projects are together, pytest automatically prefers the repository's shared examples over the offline snapshot. Update the pinned checkout in `.github/workflows/desktop.yml` when the mesh or examples change.

## Shared contract

- Use the iPhone project’s `docs/message-format/examples.json` as the common acceptance fixture. A snapshot of the 13 Apache-2.0 examples and their license lives in `tests/message-format/`. Recheck the authoritative file after any protocol change.
- Compose `#SUPPLIES 41.58638,-93.67435 | Drill · Water pickup`. Send coordinates as latitude then longitude. MapLibre uses the reverse order. Keep the entire outgoing message within 165 UTF-8 bytes. Use `NOLOC` for withheld locations.
- Incoming typed reports accept intersections joined with `&`, `/`, `@`, `+`, `and` or `at`. Prefer explicit direction and suffix matches, collapse nearby junctions within 150 m and disclose selection when only one candidate is within 10 km of central Des Moines. The OSM extracts have different boundaries. Use coordinates for a portable pin.
- Treat HERE as pending until a matching position within 60 seconds and 100 m uncertainty is available. Desktop limits correlation to broadcast positions received on the selected channel, excludes zero coordinates and requires usable timestamps. The phone can also consult a cached node position. Compare these paths on hardware.
- Preserve raw text. Ignore reactions, direct messages and unrelated channels. The node number is temporary transport metadata. Field 22 on the radio packet indicates radio verification. Keep that label separate from report status. An unsigned SOS is an unverified message and cannot summon help.
- Do not assign a binary port or emit signatures until the two clients agree on the byte format and common test vectors.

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

The desktop can also run `python run.py --test-mesh` using its normal launcher. This mode is separate from `--demo`, which has no radio at all. The standalone comparison is for the iPhone preview’s current SQLite schema.

## Remaining checks

Repeat the reverse direction once the phone can send. Exercise real firmware 2.7.26, Bluetooth reconnect with the phone locked, airtime, packet loss and the 2.8 signature flag separately. Neither a passing simulator drill nor an unsigned report establishes that a person received or verified a message.
