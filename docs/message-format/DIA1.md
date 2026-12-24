# DIA1 signed reports and QR contacts

Proposed for interoperability testing. Apache-2.0. Draft 1 readable messages remain valid. No agreement on production use or hardware measurements is implied. See [two report vectors and one contact](dia1-vectors.json). The example signing key was generated in memory and discarded. Hex fields in the JSON represent bytes.

## Readable report

Send plain UTF-8 text on the channel's ordinary text port first. For signed reports append exactly one ASCII space, `[D1:`, 32 lowercase hexadecimal digits identifying the report, and `]`. The suffix costs 38 bytes of the 165-byte budget. Keep it in the raw text and remove it for display and parsing. No trimming or normalization before hashing. The suffix alone proves nothing.

Use a tag followed by a single space, then either uppercase `NOLOC` or decimal latitude,longitude with two to five fractional digits, no internal spaces and no plus signs. Details, if any, follow ` | `. Do not put coordinates in NOLOC details. Ordinary chat, HERE, street names and SOS do not use this envelope.

Generate eight fresh random bytes for each new report. The report ID is the first 16 bytes of SHA-256 over the concatenation of ASCII `DIA1`, the 32 raw public key bytes and the eight nonce bytes. Reuse both original packets when retrying the same report.

## Binary companion

Send the 152 raw bytes on the same channel using PRIVATE_APP (256). Ignore other magic values. Integers use network byte order. Offsets are zero-based.

| Offset | Bytes | Value |
|---:|---:|---|
| 0 | 4 | ASCII DIA1 |
| 4 | 32 | Ed25519 public key |
| 36 | 8 | Nonce |
| 44 | 4 | Nonzero unsigned Unix observation time, seconds UTC |
| 48 | 4 | Signed latitude in hundred-thousandths of a degree |
| 52 | 4 | Signed longitude in hundred-thousandths of a degree |
| 56 | 32 | SHA-256 of exact UTF-8 text including ID suffix |
| 88 | 64 | Ed25519 signature over bytes 0–87 followed by the 16 raw report ID bytes |

NOLOC requires both signed coordinate fields to equal −2147483648. Enforce latitude ±90 and longitude ±180. Recompute the ID, compare the full text digest and coordinates, and verify the signature. Match the same channel and transmitting node in either order. A node number is routing metadata only. Cache early valid companions with a bound. Suppress duplicate transmissions. A companion never creates a pin. Mismatched or missing companions leave readable text usable with its original source label. A match updates only provenance, never review status or a manually adjusted pin. Display observation time separately from receipt time. A signed message can be replayed.

## Offline contact

QR content is ASCII `DIA1:` followed by unpadded base64url of the concatenation of the 32 raw Ed25519 public key bytes, the callsign bytes, and a 64-byte Ed25519 signature. Callsigns match `[A-Za-z0-9][A-Za-z0-9_-]{0,23}`. Sign ASCII `Decentral IA contact v1`, one zero byte, the public key and the callsign, in that order. Reject malformed or noncanonical encodings and invalid signatures.

Show the full public key in hex. Require a human comparison with the contact before accepting. A callsign is a label. A valid unknown signature is App-signed with an unknown signer. A revoked key remains revoked even if scanned again. Never transmit private keys in contacts.

## Swift acceptance

Use CryptoKit Curve25519.Signing with raw key bytes. Verify both vectors, including the multibyte description. Flip one byte of text or signature and expect no upgrade. Repeat with the two packets reversed, then suppress the companion entirely. Check that scanning the contact requires confirmation and that only the same key receives the callsign. Return a Swift-generated vector for desktop tests before freezing the format.

Run `swift docs/message-format/verify-dia1.swift` from the repository root on macOS to check the bundled public vectors with CryptoKit. This fixture check expects well-formed JSON. It is not an input parser for untrusted traffic.
