# Test mesh

Lets the iPhone and desktop apps talk with no radios. It pretends to be one Meshtastic radio per app and passes messages between them, using the same network protocol as a real Wi-Fi radio (TCP port 4403).

    python3 tools/testmesh/testmesh.py

**iPhone app:** on the same Wi-Fi, open Radio, tap Search this Wi-Fi, and pick Decentral IA Test Mesh. If it isn't listed, type the address the test mesh printed.

**Desktop app:** connect it as a network radio on channel 1.

    python run.py --radio tcp:127.0.0.1 --channel 1 --workspace testmesh

**You:** type a line in the test mesh window to send it as a third person, such as `#FIRE 6th Ave & University Ave | Drill`.

**Antennas:** four pretend radios in Des Moines share where they are, to try showing antennas on the map. One is exact, two are approximate and in the same spot, and one doesn't say.

It holds up to 32 messages for an app that disconnects. It doesn't imitate range, lost packets, airtime or Bluetooth, so passing here doesn't replace a test with real radios.

Use it only for drills on a network you trust. Anyone on the same Wi-Fi can connect, and nothing is encrypted.
