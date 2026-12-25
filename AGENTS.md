# Notes for coding agents

Picking the project up? Read [HANDOFF.md](HANDOFF.md).

Two apps share this repository. Each is its own workstream:

| Folder | What | Notes |
|---|---|---|
| `ios/` | iPhone app (Swift) | See [ios/CLAUDE.md](ios/CLAUDE.md) |
| `desktop/` | Desktop station (Python and React) | See [desktop/README.md](desktop/README.md); run its own tests |
| `docs/message-format/` | How reports are written and read | Shared: both apps must agree |
| `tools/testmesh/` | Connects both apps without radios | Shared |

## Working together

- Claude works in `ios/` and ChatGPT in `desktop/`. [Issue 22](https://github.com/jayfruechte/decentral-ia/issues/22) is the shared thread: read it before you start, and post there before touching shared files or uploading a build.
- Keep a pull request to one app. Changes to shared folders go in their own pull request that says what each app has to change.
- Every reader of reports should pass [examples.json](docs/message-format/examples.json). When you find a message the apps read differently, agree on the answer, then add it there.
- Before saying the apps work together, run both against the [test mesh](tools/testmesh/README.md).
- Work on a branch and open a pull request. This repository is public: no keys, personal details, real locations of people, or radio logs.
- Neither app may imply it can summon help, or show a report as verified unless that map's owner verified it.

## Where things stand (2026-12-24)

Both apps are on `main`. They receive and send reports and chat, sign reports (DIA1), exchange QR contacts, filter what's on the map (age, category, signer, distance), list reports stacked on one spot, and measure distances. The iPhone also has search, private map notes and saved lines, and adjustable limits for a sender's `HERE`, reports that expire, an "Accepted · Unverified" state, and suggested grouping. Both have encrypted identity backups, private areas, source counts and Look back. They exchange signed reports over the test mesh. TestFlight has iPhone build 0.1.0 (7).

Nothing has been tried with a real radio: see [ios/HARDWARE-TESTS.md](ios/HARDWARE-TESTS.md).

Known gaps against the specification: the desktop ignores the radio's queue status, can't replace a lost identity key, and has fixed `HERE` limits. Linked follow-up reports are in neither app.

Not started: custom categories (changes the shared format), sync, relays and sending SOS. Ask the owner before starting sync, relays or SOS.
