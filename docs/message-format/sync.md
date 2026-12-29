# Syncing one person's phone and desktop (proposed)

Copies one owner's own decisions and private map between their iPhone and their desktop station, over their own Wi-Fi. Licensed under Apache 2.0. **It is never sent by radio or over the internet, and is not for sharing with other people.**

## What is copied
- **Reviews** of reports both devices have: accepted, verified or declined, the review note, a moved pin, and how long that one report stays on the map.
- **Private map:** notes, lines and areas.

**Never copied:** signing keys, channel keys, contacts, revocations, chat, Bitcoin transactions, radio positions, coverage, groups, [shared layers](shared-layers.md), [member roles](member-roles.md), filters and settings. Reports themselves aren't copied either; a [reports file](reports-file.md) does that.

## Never losing anything
The phone does all the comparing. The desktop only describes what it has and applies a list of changes.

1. **The phone remembers the last sync**, called the *base*. A thing missing on one side was deleted there only if it is in the base. Clocks are never compared.
2. **The base belongs to one desktop database.** A desktop started with another radio, channel or workspace opens another database, which may be empty. Each has a random `store` ID, and a `counter` that goes up by one with every sync. If either differs from the base, the phone treats it as a first sync: it combines both sides and deletes nothing.
3. **Changes apply all together or not at all.** They name the `hash` of the state they were made from. If the desktop has changed since, it answers `stale` and changes nothing.
4. **The phone saves its side and the new base together**, only after the desktop confirms. If the confirmation is lost, the counter no longer matches, and rule 2 applies.
5. A device that can't hold an item leaves it out and says so. It never shortens it.

### Combining
Compare each part of a review by itself: the decision with its note, the moved pin, and the time on the map.

| Since the last sync | Result |
|---|---|
| Changed on one side | Take the change |
| Changed the same way on both | Nothing to do |
| A review changed differently | Leave both alone and ask the owner on the phone |
| A note or line changed on both | Keep both. The desktop's keeps its ID; the phone's gets a new one |
| Changed on one side, deleted on the other | Keep the changed one |
| Deleted on one side, unchanged on the other | Delete it |
| First sync | Combine. Notes and lines that are exactly the same become one, with the desktop's ID |

A review whose report the other device doesn't have waits, and the phone says how many are waiting.

## Values
- **A report** matches when the text hashes match **and** any of its transmissions do. `text` is the SHA-256 of the exact received text in UTF-8, in lowercase hex. `keys` holds `"radio/packet"` in decimal for every known transmission.
- **Coordinates** are whole millionths of a degree, `floor(degrees × 1000000 + 0.5)`, latitude first.
- **`keep`** is `null` for the usual time, `0` for never expires, or whole Unix seconds.
- **`note`** is empty unless the decision is `accepted` or `verified`. At most 200 Unicode code points.
- **`uid`** is 32 lowercase hex digits, random, made once per note or line.
- A **note** has 1 point and 1 to 500 code points of text. A **line** has 2 to 500 points, not all the same, and 1 to 100 code points of name. An area is a line that ends where it starts.

## Pairing
The desktop shows a QR code, also available as text:

    DIS1:192.168.1.20:4404:<32 random bytes, base64url without padding>

It works once, for 5 minutes, and stops after 5 wrong tries. The first connection makes a new lasting key, so a photo of the code is useless afterward. One phone is paired at a time.

The desktop listens only on a private Wi-Fi address (10/8, 172.16/12 or 192.168/16), only while the owner has turned sync on, and takes one connection at a time.

## Connection
TCP. Integers are big-endian. `psk` is the pairing secret, or the lasting key afterward.

1. **Phone → desktop, 49 bytes:** ASCII `DIASYNC1`; `0` for pairing or `1` for paired; the first 8 bytes of SHA-256(ASCII `DIASYNC1 id` ‖ `psk`); a new X25519 public key.
2. Desktop checks the ID against the key it holds. If it doesn't match, it closes without answering.
3. **Desktop → phone, 64 bytes:** a new X25519 public key, then `confirmD`.
4. **Phone → desktop, 32 bytes:** `confirmP`. Each side checks the other's in constant time, and sends nothing else until it matches.

With `transcript` = the phone's 49 bytes ‖ the desktop's public key, and `shared` = the X25519 result, which must not be all zeros:

    keys = HKDF-SHA256(input = shared ‖ psk, salt = SHA-256(transcript), info = "DIASYNC1 keys", 160 bytes)
    phoneToDesktop ‖ desktopToPhone ‖ cD ‖ cP ‖ lasting = keys, 32 bytes each
    confirmD = HMAC-SHA256(cD, transcript)      confirmP = HMAC-SHA256(cP, transcript)

After pairing, both keep `lasting` as the next `psk`: the desktop once `confirmP` checks out, the phone once it has read the first reply. Later connections keep the same `psk`.

**Frames.** A 4-byte length, then that many bytes of AES-256-GCM ciphertext with its 16-byte tag. The nonce is 4 zero bytes and an 8-byte count of frames already sent that way, from 0. At most 8 MB. Anything wrong closes the connection. Wait at most 15 seconds for the other side.

## Messages
Each frame is one UTF-8 JSON object.

| From | Message |
|---|---|
| Phone | `{"type":"get"}` |
| Desktop | `{"type":"state","store","counter","hash","reports":[…],"marks":[…]}` |
| Phone | `{"type":"apply","hash","reviews":[…],"put":[…],"delete":[uid,…]}` |
| Desktop | `{"type":"applied","counter","skipped":[…]}` or `{"type":"stale"}` |
| Phone | `{"type":"unpair"}`; the desktop forgets the phone and answers `{"type":"unpaired"}` |

- A **report** is `{"id","keys","text","verdict","note","moved","keep"}`. `id` is the desktop's own and lasts for one connection. `verdict` is `null`, `"accepted"`, `"verified"` or `"declined"`. `moved` is `null` or `[lat, lon]`. The state lists every report the desktop got by radio or file, or sent by radio, reviewed or not. Distress messages and damaged text are left out.
- A **review** to apply has the same fields without `keys`. `text` must still match.
- A **mark** is `{"uid","kind":"note" or "line","title","points":[[lat, lon],…]}`.
- `skipped` lists the review `id`s and mark `uid`s the desktop couldn't take, for example one with a location that doesn't exist, or on older versions a pin outside its maps. The phone keeps its own and tells the owner.
- `hash` is opaque. The phone returns what it was given.

An `apply` with nothing in it still counts as a sync.

Worked examples: [sync-vectors.json](sync-vectors.json).
