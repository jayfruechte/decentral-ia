# Notes for coding agents

Picking the project up? Read [HANDOFF.md](HANDOFF.md).

Two apps share this repository. Each is its own workstream:

| Folder | What | Notes |
|---|---|---|
| `ios/` | iPhone app (Swift) | See [ios/CLAUDE.md](ios/CLAUDE.md) |
| `desktop/` | Desktop station (Python and React) | See [desktop/README.md](desktop/README.md); run its own tests |
| `docs/message-format/` | How reports are written and read | Shared: both apps must agree |
| `site/` | Website and map maker | See [site/README.md](site/README.md). Keep its builder in step with `tools/map/build.py` |
| `tools/testmesh/` | Connects both apps without radios | Shared |

## Working together

- Claude works in `ios/` and ChatGPT in `desktop/`. [Issue 22](https://github.com/jayfruechte/decentral-ia/issues/22) is the shared thread: read it before you start, and post there before touching shared files or uploading a build.
- Keep a pull request to one app. Changes to shared folders go in their own pull request that says what each app has to change.
- Every reader of reports should pass [examples.json](docs/message-format/examples.json). When you find a message the apps read differently, agree on the answer, then add it there.
- Before saying the apps work together, run both against the [test mesh](tools/testmesh/README.md).
- Work on a branch and open a pull request. This repository is public: no keys, personal details, real locations of people, or radio logs.
- Neither app may imply it can summon help, or show a report as verified unless that map's owner verified it.

## Where things stand (2026-12-29)

Both apps receive and send reports and chat, sign reports (DIA1), exchange QR contacts, search and filter, keep private notes, lines and areas, look back, group and expire reports, add follow-ups, list useful places offline, add maps of anywhere in the world, show known antennas from a public node map, map radio coverage, hand reports over as a file, pass along signed Bitcoin transactions, add custom categories, sync one owner's phone and desktop, show weather alerts, confirm someone else's report, draw circles and freehand, show radio antennas, share chosen drawings as layer files, and give group roles. The iPhone can listen to several channels. They exchange signed reports over the test mesh.

**One desktop app on the owner's Mac:** `/Applications/Decentral IA.app`. Build it from `main` with `desktop/scripts/package.py` and replace that copy only when the owner asks. Test builds stay out of Applications and get deleted when the test is over. Station details shows the version, build time and commit.

Nothing has been tried with a real radio: see [ios/HARDWARE-TESTS.md](ios/HARDWARE-TESTS.md).

Both apps let people name their own categories. They follow [docs/message-format/custom-categories.md](docs/message-format/custom-categories.md) and change nothing sent by radio.

**Weather radio (experimental):** a station with a USB receiver decodes NOAA alerts and passes them along as `#WEATHER NOLOC` reports. Follow [weather-alerts.md](docs/message-format/weather-alerts.md). Sending starts off, tests are never sent, practice alerts are refused with a real radio, and no app may call an alert verified. Setup: [raspberry-pi.md](docs/raspberry-pi.md).

The owner asked for sync on 2026-12-25. It follows [docs/message-format/sync.md](docs/message-format/sync.md): one owner's own iPhone and desktop, over their own Wi-Fi, started by hand. The desktop's sync port is separate from the dashboard, which stays on loopback.

**Maps of anywhere:** people make a `.diamap` on the website, and both apps open it. The iPhone app makes no web requests. The desktop makes two, each only when its owner turns it on or asks: the Weather Service feed and the public list of known antennas.

**Known antennas** come from [meshmap.net](https://meshmap.net). They aren't radios on this mesh, so keep them apart. Never commit a real list, and leave out trackers and hidden radios.

**Betas:** run the "Desktop beta" workflow on GitHub to publish the desktop downloads. The iPhone goes to TestFlight from the owner's Mac.

Ask the owner before starting internet relays or sending SOS.
