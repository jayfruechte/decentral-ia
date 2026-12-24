# Notes for coding agents

Two apps share this repository. Each is its own workstream:

| Folder | What | Notes |
|---|---|---|
| `ios/` | iPhone app (Swift) | See [ios/CLAUDE.md](ios/CLAUDE.md) |
| `desktop/` | Desktop station (Python and React), on the `desktop/station` branch until merged | Run its own tests |
| `docs/message-format/` | How reports are written and read | Shared: both apps must agree |
| `tools/testmesh/` | Connects both apps without radios | Shared |

## Working together

- Stay in your app's folder. Changes to shared folders go in their own pull request that says what the other app has to change.
- Every reader of reports should pass [examples.json](docs/message-format/examples.json). When you find a message the apps read differently, agree on the answer, then add it there.
- Before saying the apps work together, run both against the [test mesh](tools/testmesh/README.md).
- Work on a branch and open a pull request. This repository is public: no keys, personal details, real locations of people, or radio logs.
- Neither app may imply it can summon help, or show a report as verified unless that map's owner verified it.

## Where things stand (2026-12-23)

The iPhone app receives reports by Bluetooth or Wi-Fi and shows them on its map. It can't send, verify, decline or show chat yet. Bluetooth is untested with a real radio. The desktop app connects to the test mesh unmodified, and its reports reach the iPhone app in the simulator. Its parser passes all 13 shared examples.

### Requested desktop changes

1. Merge `main` into `desktop/station`, then open a pull request for the desktop app.
2. Add a desktop test that runs `docs/message-format/examples.json`.
3. Treat a known tag with nothing after it, such as `#fire`, as chat. `#SOS` alone stays a report.
4. Find a corner when details surround it without a ` | `, and keep the details. Today these lose both the location and the details:
   - `#FIRE 6th Ave & University Ave garage on fire`
   - `#FIRE garage on fire at 6th Ave & University Ave`
5. Accept `SUPPLIES` as well as `SUPPLY` for the supplies category. The format lists `SUPPLIES`, so send that one.
6. Keep sending ` | ` between the place and the details, and coordinates instead of `HERE`.
7. Pin a repeated corner when only one match is near central Des Moines, and say so on the report. The owner decided this on 2026-12-23. The rule is in the [message format](docs/message-format/README.md): `6th & University` is pinned at about 41.6008, -93.6258 with a note, and `14th & Grand` still goes to review.

If one of these is wrong for the desktop, say so in the pull request instead of working around it.
