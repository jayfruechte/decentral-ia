# Decentral IA message format

Draft 1. Licensed under Apache 2.0.

## Reports
A report is a plain text message on a shared channel, so people can read and type it in any client.

    #TAG place description

**Tag.** Letters, digits, `_` or `-`, any case. Known tags: `FIRE` `ROAD` `POWER` `FLOOD` `WEATHER` `MEDICAL` `HAZARD` `WATER` `SHELTER` `SUPPLIES` `COMMS` `INFO`. A receiver keeps an unknown tag as written.

**Place.** One of:

| Form | Example |
|---|---|
| Latitude, longitude, with at least two decimals | `41.600,-93.625` |
| Two crossing streets joined by `&`, `/`, `@`, `+`, `and` or `at` | `6th & University` |
| `HERE`, first after the tag: the sender's own position, sent separately by the radio | `HERE` |
| `NOLOC`: the sender chose not to share a place | `NOLOC` |

**Details.** ` | ` (space, bar, space) may separate the place from the details. Software should send it; people can leave it out.

**What a receiver does**
- Known tag with any text after it: a report. If the place isn't clear, a person must review it. The receiver must not guess.
- Street names that cross in more than one place: if exactly one of them is within 10 km of central Des Moines (41.59, -93.625), pin that one and note on the report that the names also cross in another town. Otherwise a person must review it. So `6th & University` is pinned, and `14th & Grand` goes to review.
- Maps of other places can be added. Streets in them count as further places a crossing could be, and never move the 10 km area. Only the map's owner can change where that area is. So adding a map may send a crossing to review, but never pins it in a different town.
- Unknown tag: a report only if the place is a coordinate, crossing or `HERE`, or the message contains ` | `.
- A tag with nothing after it, or a tag later in the message: ordinary chat.
- `#SOS`, even alone: shown prominently as an unverified distress message.
- `HERE` is used only if the sender's position is recent and exact. Both apps start at 60 seconds and 100 meters, and let the owner change that.
- One transmission is identified by sending radio and packet number, and counted once.

Software that sends reports should use coordinates, not `HERE`.

[examples.json](examples.json) lists messages and how to read them. Every implementation should pass it.

## Weather alerts (experimental)
A station with a weather radio receiver can pass National Weather Service alerts along as ordinary `#WEATHER NOLOC` reports: [weather-alerts.md](weather-alerts.md).

## Signatures
A small signed companion message follows each signed report. Until it arrives and is checked, the report is Unsigned. Both apps use [DIA1](DIA1.md). It hasn't been measured on real radios yet.

## Identity backup (proposed)
[Encrypted identity backup](identity-backup.md) describes the file that lets a person restore their signing key in either app. It is never sent by radio.

## Custom categories (proposed)
[Custom categories](custom-categories.md) let a group name its own tags. Reports are sent the same way; only the names, icons and colors are shared, by QR code or text.

## Follow-ups (proposed)
[Follow-ups](follow-ups.md) add news to a report already sent, such as "fire's out". They're readable text that doesn't start with `#`.

## Shared checks (proposed)
[Shared checks](shared-checks.md) let a person tell the group they checked a report themselves. They change nothing on anyone else's map.

## Member roles (proposed)
[Member roles](member-roles.md) let a group's organizer say who sends reports, adds follow-ups or checks reports. They're labels, not locks.

## Reports file (proposed)
[A reports file](reports-file.md) lets someone catch up from a person nearby without a radio. It is never sent by radio.

## Shared map layers (proposed)
[A shared layer](shared-layers.md) hands chosen notes and drawings to other people as a signed file. It is never sent by radio.

## Bitcoin transaction relay (proposed)
[Bitcoin transaction relay](bitcoin-relay.md) carries a transaction a wallet has already signed to someone who can submit it. Neither app holds keys or signs.

## Sync (proposed)
[Sync](sync.md) copies one owner's reviews and private map between their own iPhone and desktop station over their own Wi-Fi. It is never sent by radio.
