# Member roles

Proposed. Apache-2.0. Examples: [member-roles-vectors.json](member-roles-vectors.json).

Lets a group's organizer say what each member is there to do: send reports, add follow-ups, or check reports. It's a small signed message, sent only when the organizer asks to. Readable text isn't sent, so standard clients show nothing.

## What it isn't

- **Not a lock.** Everyone with the channel key can read everything on the channel and send to it. A role can't stop that, and software must say so where roles are given. To remove someone, change the channel key.
- **Not proof.** It says only that the holder of one key named another key.
- **Not automatic.** It counts only on the maps of people who chose that organizer. Nobody is an organizer until then.

## Frame

153 bytes, sent on the group's own private channel using PRIVATE_APP (256). Integers use network byte order. Readers of [DIA1](DIA1.md) and [shared checks](shared-checks.md) already ignore other magic values.

| Offset | Bytes | Value |
|---:|---:|---|
| 0 | 4 | ASCII `DRL1` |
| 4 | 1 | What the member does: the sum of the values below. 0 takes the role back |
| 5 | 4 | Nonzero Unix time, seconds UTC |
| 9 | 16 | The channel: first 16 bytes of SHA-256(ASCII `Decentral IA channel v1`, one zero byte, then the channel's key) |
| 25 | 32 | Ed25519 public key of the member |
| 57 | 32 | Ed25519 public key of the organizer |
| 89 | 64 | Ed25519 signature over bytes 0–88 |

| Value | Role |
|---:|---|
| 1 | Sends reports |
| 2 | Adds follow-ups |
| 4 | Checks reports |
| 8 | Reserved for editing shared layers. Don't send it |

The channel's key is the 16 or 32 bytes the radio uses. Its name isn't included, so renaming the channel changes nothing. Changing the key ends every role, and the organizer gives them again.

## What an organizer's software does

- Send only when the person asks to, for that member, and only after they chose themselves as organizer.
- Give roles only to a contact whose key isn't revoked, and never to the organizer's own key.
- Use a time later than the last one sent for this member on this channel, even if the clock went backwards.
- Offer to send a role again. Members who were out of range or joined later never got it, and nothing says who did.
- Send it after reports, signatures, chat and follow-ups. Don't send one more than 15 minutes old without asking.

## What a reader's software does

- Discard a frame with the wrong length, the wrong first four bytes, a zero time, the same key as member and organizer, a bad signature, or a channel that isn't the one it was heard on.
- Ignore values it doesn't know in byte 4, and use the rest. Refusing the frame would leave an older role in force.
- For one channel, organizer and member, keep only the frame with the latest time. If two have the same time, keep only the roles both give. Keep a role that was taken back, so an old frame sent again changes nothing.
- Let the person choose one organizer for a channel, from their contacts or themselves. Start with none.
- Use only the chosen organizer's frames. Software may discard frames from keys that aren't contacts.
- Use none from a revoked organizer, and none about a revoked member. Decide this when showing it, because contacts change.
- An organizer can't make someone else an organizer.

## What a role changes

Only what is shown beside something **signed** by that member:

| Role | Shown on |
|---|---|
| Sends reports | Their [signed reports](DIA1.md) |
| Adds follow-ups | Their signed [follow-ups](follow-ups.md) |
| Checks reports | Their [shared checks](shared-checks.md) |

Name the organizer, such as "Ann chose them to check reports".

- A role never hides, drops, verifies, declines, moves, groups or expires anything, and never adds to a source count.
- With no role, show nothing. Never say "not allowed". Anyone can leave a report unsigned or make a new key, so a warning would only mislead.
- An unsigned report has no key, so it has no role. Never guess one from a radio's number or a name.
- Roles never appear on `#SOS`, and nothing about roles changes how it's shown.

[Sync](sync.md) doesn't copy roles or the choice of organizer.
