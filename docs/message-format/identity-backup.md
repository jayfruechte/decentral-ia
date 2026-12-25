# Encrypted identity backup, version 1

Proposed. Apache-2.0. One small file that holds a person's signing key and callsign, locked with a passphrase, so either app can restore it. See [the test file](identity-backup-vector.json).

This never goes over the radio. The apps only save it where the owner chooses.

## File

89 to 112 bytes. Integers use network byte order. Suggested name: `Decentral IA identity.diakey`.

| Offset | Bytes | Value |
|---:|---:|---|
| 0 | 8 | ASCII `DIABACK1` |
| 8 | 4 | PBKDF2 rounds, unsigned |
| 12 | 16 | Random salt |
| 28 | 12 | Random nonce |
| 40 | 33–56 | Encrypted: the 32-byte Ed25519 private key, then the callsign in ASCII |
| end | 16 | AES-GCM tag |

- **Passphrase.** Normalize to Unicode NFC, then encode as UTF-8. When making a backup, require 12 to 256 Unicode code points, counted after normalizing. Don't trim it.
- **Key.** PBKDF2 with HMAC-SHA256, 32 bytes out. Write 600,000 rounds. Before doing any work, refuse files asking for fewer than 600,000 or more than 5,000,000.
- **Encryption.** AES-256-GCM. The first 40 bytes of the file are the additional authenticated data.
- **Every backup** gets a fresh salt and nonce.

## Reading one

1. Refuse a file shorter than 89 or longer than 112 bytes, a wrong first eight bytes, or rounds out of range.
2. A failed decryption means a wrong passphrase **or** a damaged file. Say both: they can't be told apart.
3. Check the callsign against the contact rules in [DIA1](DIA1.md#offline-contact).
4. Show the callsign and the whole public key, and ask before replacing a key already on the device.

## Rules

- **A revoked key stays revoked.** If this device has the key marked revoked, refuse to restore it.
- Say plainly: anyone with the file and its passphrase can sign as this person, and nobody can recover a forgotten passphrase.
- Never keep the passphrase, or save an unencrypted copy.
- The file holds no contacts, channel keys, reports or chat. Contacts have to be confirmed again on a new device.
- Restoring doesn't revoke anything elsewhere. After losing a device, replace the key and ask contacts to revoke the old one.
