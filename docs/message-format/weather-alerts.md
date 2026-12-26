# Weather alerts passed along (experimental)

A station with a weather radio receiver hears a National Weather Service alert and passes it to the mesh as one ordinary report. Licensed under Apache 2.0.

**This is not a replacement for a weather radio or phone alerts.** The mesh can drop or delay a message, and anyone on the channel can type one. No signature here comes from the National Weather Service, so an app must show these as unverified, like any report.

## Message
    #WEATHER NOLOC | Tornado Warning until 8:00 PM: Dallas, Polk [SAME TOR 1520015+0045 KDMX-NWS 019049 019153]

- It is a normal [report](README.md), so older apps and other Meshtastic clients can read it. `NOLOC`, because an alert covers an area. Never pin the middle of a county.
- **Words:** the event, the end time in local time (with the weekday if it isn't today), and the names of the counties.
- **Brackets,** for software: `SAME`, the 3-letter event, the start in UTC as day of year, hour and minute (`JJJHHMM`), the length (`+HHMM`), the station that issued it (with `-` for any `/` or space), then the county codes in order. These come from the alert's own header.
- List only the counties the station's owner chose. If they don't all fit in 165 bytes, name as many as fit, then ` +3 more`, and leave the same ones out of the brackets.
- If the station signs it, `[D1:…]` goes last, as on any report.

## Rules for a station
- Off until the owner turns it on. They choose the counties and the events.
- **Never send a test** (`RWT`, `RMT`, `NPT`, `DMO`), an alert that has ended, or a made-up or replayed one. A drill belongs on a pretend mesh, with `DRILL` before the event.
- Send each alert once. The same event, start, length and issuing station is the same alert. Skip it only if others on the mesh have already named every county you would.
- If the alert's times and the station's clock disagree, trust the alert: it was just on the air. Send it, and warn the owner about the clock.
- An alert goes ahead of everything else waiting.
- Never play or transmit the alert tones themselves.
- Say when the receiver has gone quiet. No alerts must not look the same as no reception.

## Rules for a reader
- Read the brackets only at the end of a `#WEATHER` report, before any ` [D1:…]`. If they don't fit the form, show the words and nothing more.
- The year isn't sent. Use the one that puts the start closest to when the message was heard.
- If the start is more than a day from when it was heard, show the words and nothing more.
- Stations name different counties of the same alert. Combine them, and show any `+3 more`.
- Stop showing it as active when it ends. Keep the report.
- Shade a county, if the app has its outline. Say it is the whole county, not the storm's path.

Examples: [weather-alerts.json](weather-alerts.json).
