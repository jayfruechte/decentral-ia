# Decentral IA

**Early development**

Decentral IA is a planned native iPhone app for sharing short reports on one private radio channel around Des Moines, Iowa. The goal is to place a report on an offline map built from OpenStreetMap data, then let each recipient verify or decline it independently. The first release will work without a server or desktop computer.

This repository contains the proposed design and acceptance tests. The [iPhone app](ios/README.md) is in early development and can't send reports yet. There is no public release and no emergency response capability.

## Start here

1. Read the [product specification](Product%20specification.md) for the user workflow, privacy boundaries and scope of the first release.
2. Review the [implementation plan](Implementation%20plan.md) for the Swift architecture, radio protocol, release sequence and pass/fail tests.
3. [Open an issue](https://github.com/jayfruechte/decentral-ia/issues/new) for an unresolved question or [propose a change by pull request](CONTRIBUTING.md).

To try the apps without radios, use the [test mesh](tools/testmesh/README.md). Everything that sends or reads reports should follow the [message format](docs/message-format/README.md).

## Review priorities

- **Radio interoperability.** Can the receiver reliably match readable reports with late, missing or duplicated signatures across the target firmware versions?
- **Offline operation.** What happens if the screen locks, the radio restarts or a queued report becomes stale?
- **Identity and privacy.** Can a reviewer distinguish a verified signature from a verified incident? What remains exposed after a channel member leaves?
- **Release readiness.** Check the airtime assumptions, offline map packaging, licensing and hardware tests. Mark estimates separately from measured results.

Keep proposed changes focused on the first release. Please use synthetic examples and omit channel keys, personal coordinates and identifying radio logs from public submissions.

## Project notices

The app is licensed under [GPL-3.0](LICENSE). The independently authored message format is under [Apache-2.0](docs/message-format/LICENSE). The [implementation plan](Implementation%20plan.md#publication-checks) covers the license files and checks required before distribution.

Map data will credit [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright). Decentral IA is designed to work with Meshtastic® radios. Meshtastic® is a registered trademark of Meshtastic LLC. This project is not affiliated with or endorsed by Meshtastic.
