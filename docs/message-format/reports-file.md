# Reports file

Proposed. Apache-2.0. Examples: [reports-file-vectors.json](reports-file-vectors.json).

Lets someone who was out of range catch up from a person nearby, by AirDrop, a cable or a memory card. No radio or internet needed. The file name ends in `.diareports`.

**It isn't encrypted.** Anyone holding the file can read the reports and their locations. Software must say so before making one.

## Contents

UTF-8 JSON:

```json
{
  "format": "decentral-ia-reports",
  "version": 1,
  "channel": "Neighbors",
  "made": 1798200000,
  "messages": [
    {"from": 3663335988, "packet": 2676915564, "heard": 1798190000,
     "text": "#ROAD 41.60000,-93.62500 | Tree down", "companion": "base64, optional"}
  ]
}
```

| Field | Value |
|---|---|
| `channel` | The channel's name, as a label only |
| `made`, `heard` | Unix seconds, UTC |
| `from`, `packet` | Sending radio and packet number, 1 to 4294967295 |
| `text` | Exactly as received, including any ` [D1:…]` |
| `companion` | The report's 152-byte DIA1 companion in standard base64 with padding, when its signature was valid |

One file holds one channel. Include reports and [follow-ups](follow-ups.md). **Leave out everything else:** chat, review decisions, private notes and drawings, moved pins, groups, contacts, names, radio positions and signal readings.

## Limits

At most 5 MB and 5,000 messages. Text is 1 to 233 bytes. Refuse the whole file if it's too big, isn't this format, or has another version. Skip a message that breaks a rule, and say how many were skipped. Ignore fields you don't know.

## What an importer does

The person who made the file could have changed anything in it. **Only a valid companion proves anything**, and it proves the text, not when it was heard.

- Ask which of your channels the reports belong to. Read each text again with your own rules.
- Check each companion yourself. Without a valid one, the report is unsigned and marked as coming from a file. Never show it as Radio-signed.
- Keep what you already have. If a radio later delivers the same transmission, that copy replaces the one from the file. A file never replaces a message from a radio, or one you sent.
- `HERE` goes to review. The sender's position isn't in the file.
- If `heard` is in the future, use the time of import. Skip times before 1700000000.
- An unsigned report from a file doesn't add to a source count: the radio number is only a claim.
- Import nothing from a key you've revoked as if it were trusted. It shows as revoked, as always.
- Never send imported reports by radio automatically.
