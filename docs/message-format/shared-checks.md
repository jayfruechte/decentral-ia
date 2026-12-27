# Shared checks

Proposed. Apache-2.0. Examples: [shared-checks-vectors.json](shared-checks-vectors.json).

Tells the group "I checked this report myself", or takes that back. It's a small signed message, sent only when a person asks to. Readable text isn't sent, so standard clients show nothing.

## What it isn't

- Not proof that the report is true. It says only that the holder of a key claims to have checked it.
- Not a vote. It never verifies, declines, moves, groups or expires anything on someone else's map, and never adds to a source count.

## Frame

145 bytes, sent on the report's own private channel using PRIVATE_APP (256). Integers use network byte order. [DIA1](DIA1.md) readers already ignore other magic values.

| Offset | Bytes | Value |
|---:|---:|---|
| 0 | 4 | ASCII `DCK1` |
| 4 | 1 | 1: I checked this. 0: I take that back |
| 5 | 4 | Nonzero Unix time, seconds UTC |
| 9 | 4 | The report's sending radio, or 0 |
| 13 | 4 | The report's packet number, or 0 |
| 17 | 32 | SHA-256 of the report's exact UTF-8 text, including any report ID suffix |
| 49 | 32 | Ed25519 public key of whoever checked it |
| 81 | 64 | Ed25519 signature over bytes 0–80 |

If the report's text ends with a DIA1 report ID suffix, both radio fields are 0, because sending it again changes the packet number. Otherwise neither is 0, because two people can type the same words.

## What a sender does

- Send only when the person asks to, for that report, after marking it verified. Marking it verified sends nothing by itself, and neither does a decision that arrives by sync.
- Never offer it for `#SOS`, a [weather alert](weather-alerts.md), chat, a follow-up, damaged text, or a report signed with their own key or sent from their own radio.
- Never send the person's review note or a pin they moved.
- Use a time later than the last one sent with this key for this report, even if the clock went backwards.
- If the person stops treating a shared report as verified, offer to take it back. Don't do it for them.
- Send it after reports, signatures, chat and follow-ups. Don't send one more than 15 minutes old without asking.

## What a receiver does

- Discard a frame with the wrong length, the wrong first four bytes, another value in byte 4, a zero time, only one radio field set, or a bad signature.
- With both radio fields 0, it's about every copy of a report on the same channel with exactly that text, which must end with a report ID suffix. Otherwise it's about the report with that text and transmission, whose text must not.
- Work that out when showing it. A frame can arrive before its report.
- For one key and one report, keep only the frame with the latest time. If two have the same time, keep the one that takes it back. Keep those that take it back, so an old frame sent again changes nothing.
- Don't show one from the key that signed the report, from the reader's own key as someone else's, or from a revoked key. Decide this when showing it, because contacts change.
- Name the reader's contacts. Count other keys separately, and say they're unknown. Anyone can make any number of keys, so don't call them people or confirmations.
- Limit how many are stored, dropping the oldest from unknown keys first.
