# Shared map layers

Proposed. Apache-2.0. Examples: [shared-layers-vectors.json](shared-layers-vectors.json).

Lets someone pick certain notes, lines and areas from their private map and hand them to others as one named layer, such as "Block party route". Everything they don't pick stays private.

A layer is a file ending in `.dialayer`, passed along by AirDrop, a cable or a memory card. It's too big for the radio, and is never sent by it.

**It isn't encrypted.** Anyone holding the file can read it, see the maker's public key and pass it on. It can't be taken back. Software must say so before making one.

## File

UTF-8 JSON, at most 2 MB:

```json
{"format": "decentral-ia-layer", "version": 1, "key": "…", "content": "…", "signature": "…"}
```

| Field | Value |
|---|---|
| `key` | The maker's 32-byte Ed25519 public key, the same one that signs their [reports](DIA1.md) |
| `content` | The exact bytes below |
| `signature` | 64-byte Ed25519 signature over the ASCII bytes `Decentral IA layer v1`, one zero byte, then the content bytes |

All three are standard base64 with padding. **Check the signature first, then read those same bytes.** Never rebuild the JSON to check it: two programs won't write it the same way.

## Content

UTF-8 JSON:

```json
{
  "layer": "00112233445566778899aabbccddeeff",
  "revision": 1798300000,
  "name": "Block party",
  "items": [
    {"kind": "note", "title": "Water table", "points": [[41600000, -93625000]]},
    {"kind": "line", "title": "Route", "points": [[41600000, -93625000], [41601000, -93625000]]}
  ]
}
```

| Field | Value |
|---|---|
| `layer` | 32 lowercase hex digits, random, made once per layer |
| `revision` | Unix seconds when this version was made, from 1700000000 to 99999999999. Always more than the last one, even if the clock went backward |
| `name` | 1 to 60 Unicode code points |
| `items` | 1 to 200, with at most 20,000 points in all |

A **note** has 1 point and 1 to 500 code points of text. A **line** has 2 to 500 points, not all the same, and 1 to 100 code points of name. An area is a line that ends where it starts. Points are whole millionths of a degree, latitude first, as in [sync](sync.md). A name or title can't be only spaces.

Refuse the whole file if anything breaks a rule. Ignore fields you don't know.

## What the maker's software does

- Start with nothing picked. Show exactly what will go out, with its full text, before making the file.
- Never pick for the person, and never include reports, reviews, moved pins, contacts, radio positions, or the IDs that sync uses.
- Later changes to the drawings reach nobody until the person makes a new file. If nothing has changed, make the same file again.

## What the reader's software does

- Show the layer's name, what's in it and who signed it, and ask before adding it.
- Name the maker only from the reader's own contacts. Otherwise say the key is unknown. Say so if it's been revoked, and decide that when showing it, because contacts change.
- The key and `layer` together say which layer it is. The same `layer` from another key is another layer.

| The reader has | Then |
|---|---|
| Nothing | Offer to add it |
| An older revision | Offer to replace it |
| The same one | Say it's already here |
| A newer revision | Say so, and change nothing |
| Another one with the same revision | Say the two differ. Keep the one that's here unless the person replaces it |

- Draw it differently from the reader's own drawings. Let them hide or remove it. They can't edit it.
- Keep it apart from their private map, so sync and their own shared layers never pick it up.
- It isn't a report. It never adds to a count, changes a review or places a pin for a report.
