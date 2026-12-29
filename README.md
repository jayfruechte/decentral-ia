# Decentral IA

**Beta.** [Website and downloads](https://jayfruechte.github.io/decentral-ia/) · [Make a map of anywhere](https://jayfruechte.github.io/decentral-ia/maps/)

Decentral IA shares short reports on one private radio channel. It started in Des Moines, Iowa and works anywhere. Reports appear on an offline map built from OpenStreetMap data, and each recipient verifies or declines them independently. It needs no server, account or internet connection.

There are two apps:

- [iPhone](ios/README.md): receive and send reports and chat, sign reports, exchange contacts by QR code, filter the map and keep private notes.
- [Desktop station](desktop/README.md) (preview): the same readable reports on a computer, with signing and contacts.

Both are early. They work together over the [test mesh](tools/testmesh/README.md), but **neither has been tested with a real radio**. Downloads are betas, and there is no emergency response capability: it cannot summon help.

## Start here

1. Read the [product specification](Product%20specification.md) for the user workflow, privacy boundaries and scope of the first release.
2. Review the [implementation plan](Implementation%20plan.md) for the Swift architecture, radio protocol, release sequence and pass/fail tests.
3. [Open an issue](https://github.com/jayfruechte/decentral-ia/issues/new) for an unresolved question or [propose a change by pull request](CONTRIBUTING.md).

What still needs real hardware is listed in [HARDWARE-TESTS.md](ios/HARDWARE-TESTS.md). Everything that sends or reads reports should follow the [message format](docs/message-format/README.md).

## If someone leaves the group or a phone is lost

A report's signature only says which key made it. Removing access is a radio job:

1. Make a new channel key and load it on every radio that stays. Until then the old radio can still read and send.
2. In each app, revoke the lost or departed person's contact. Their old reports stay, marked as a revoked key.
3. If your own phone or computer is lost, make a new identity and have each person check the new key with you directly. Ask them to revoke the old one.

Nothing already received can be recalled.

## Review priorities

- **Radio interoperability.** Can the receiver reliably match readable reports with late, missing or duplicated signatures across the target firmware versions?
- **Offline operation.** What happens if the screen locks, the radio restarts or a queued report becomes stale?
- **Identity and privacy.** Can a reviewer distinguish a verified signature from a verified incident? What remains exposed after a channel member leaves?
- **Release readiness.** Check the airtime assumptions, offline map packaging, licensing and hardware tests. Mark estimates separately from measured results.

Please use synthetic examples and omit channel keys, personal coordinates and identifying radio logs from public submissions.

## Project notices

The app is licensed under [GPL-3.0](LICENSE). The independently authored message format is under [Apache-2.0](docs/message-format/LICENSE). The [implementation plan](Implementation%20plan.md#publication-checks) covers the license files and checks required before distribution.

Map data will credit [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright). Decentral IA is designed to work with Meshtastic® radios. Meshtastic® is a registered trademark of Meshtastic LLC. This project is not affiliated with or endorsed by Meshtastic.
