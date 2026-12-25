# Follow-ups

Proposed. Apache-2.0. Examples: [follow-up-vectors.json](follow-up-vectors.json).

A follow-up adds something to a report already sent: "one lane open", or "fire's out". It's a plain text message on the same channel as the report, readable in any client.

    Update ROAD @4f2a9c0de1b75830 | One lane open
    Ended FIRE @!da5a1234-9f8e7d6c | Fire's out, crews leaving

It never starts with `#`, so software that doesn't know follow-ups shows it as chat instead of pinning a second report.

## Text

`WORD TAG @REFERENCE | details`, with single spaces exactly as shown.

| Part | Value |
|---|---|
| Word | `Update` or `Ended`, written exactly so. `Ended` means the sender says it's over. |
| Tag | The report's own tag without `#`. Only for people reading in other clients. Receivers use the original report's tag. |
| Reference | Which report. One of the two forms below. |
| Details | At least one character after trimming. |

| Reference | Meaning |
|---|---|
| 16 lowercase hex digits | The first 8 bytes of a DIA1 report ID |
| `!` + 8 hex digits + `-` + 8 hex digits, all lowercase | The transmission: sending radio, then packet number |

Use the report ID when you hold a valid signature for the report. Otherwise use the transmission. A copy sent again has a new packet number, but keeps its report ID.

The whole text, including any signature suffix, is at most 165 bytes.

## Signing

Sign it like a report, with [DIA1](DIA1.md): add ` [D1:…]` and send the same 152-byte companion. Both coordinates are the missing value. Coordinates in the details are only words. They're never read as a location.

## What a receiver does

- Look for the report on the same channel. A report ID matches a report with a valid signature for that ID. If there's none, it matches a report whose text ends with that ID, but only when exactly one does.
- No match yet: keep the message, show it as chat, and attach it if the report arrives later. More than one match: leave it in chat.
- Never attach to `#SOS` or to another follow-up. Software doesn't offer to send either.
- Say who it's from: the same key as the report, a different signer, or unsigned. The same radio number proves nothing.
- Count one signed follow-up once, however often it's sent.
- **Change nothing else.** A follow-up doesn't move the pin, change the review decision, or take the report off the map. On `Ended`, software may offer to take it off, and the owner decides.
- It isn't another observation, so it doesn't add to a source count.
