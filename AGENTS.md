# Notes for coding agents

Two apps share this repository. Each is its own workstream:

| Folder | What | Notes |
|---|---|---|
| `ios/` | iPhone app (Swift) | See [ios/CLAUDE.md](ios/CLAUDE.md) |
| `desktop/` | Desktop station (Python and React) | See [desktop/README.md](desktop/README.md); run its own tests |
| `docs/message-format/` | How reports are written and read | Shared: both apps must agree |
| `tools/testmesh/` | Connects both apps without radios | Shared |

## Working together

- Stay in your app's folder. Changes to shared folders go in their own pull request that says what the other app has to change.
- Every reader of reports should pass [examples.json](docs/message-format/examples.json). When you find a message the apps read differently, agree on the answer, then add it there.
- Before saying the apps work together, run both against the [test mesh](tools/testmesh/README.md).
- Work on a branch and open a pull request. This repository is public: no keys, personal details, real locations of people, or radio logs.
- Neither app may imply it can summon help, or show a report as verified unless that map's owner verified it.

## Where things stand (2026-12-24)

Both apps are on `main`. They receive and send reports and chat, sign reports (DIA1), exchange QR contacts, and filter what's on the map. The iPhone also has private map notes and adjustable limits for a sender's `HERE`. They exchange signed reports over the test mesh. TestFlight has iPhone build 0.1.0 (3).

Nothing has been tried with a real radio: see [ios/HARDWARE-TESTS.md](ios/HARDWARE-TESTS.md).

Not started: drawing and measuring, custom categories, distance filters, grouping, sync, relays and sending SOS. Ask the owner before starting sync, relays or SOS.
