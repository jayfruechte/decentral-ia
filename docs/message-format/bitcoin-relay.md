# Bitcoin transaction relay

Proposed. Apache-2.0. Examples: [bitcoin-relay-vectors.json](bitcoin-relay-vectors.json).

Carries a Bitcoin transaction that a wallet has **already signed** across the radio, from someone without internet to someone who has it. That person copies it into any wallet or node that can broadcast.

## What it isn't

- Not a wallet. Software following this never asks for, makes or holds a seed or private key, and never signs or changes a transaction.
- Not a broadcast. A relayed transaction has done nothing until someone submits it to the Bitcoin network. "Sent to radio" must never read as paid, broadcast or confirmed.
- Not private. Everyone on the channel can read the transaction and submit it, and can link it to the sending radio.

Software must say these things where people send and receive. Submitting automatically is outside this version.

## Frame

Send on the same private channel as reports, using PRIVATE_APP (256). DIA1 readers already ignore other magic values.

| Offset | Bytes | Value |
|---:|---:|---|
| 0 | 4 | ASCII `DBT1` |
| 4 | 1 | Network: 0 main, 1 testnet, 2 signet, 3 regtest |
| 5 | 1 | Part number, from 0 |
| 6 | 1 | Number of parts, 1 to 16 |
| 7 | 8 | Transfer ID: the first 8 bytes of SHA-256 over the whole raw transaction |
| 15 | 1–152 | This part of the raw transaction |

Every part but the last carries exactly 152 bytes. The largest frame is 167 bytes, which leaves room for a 66-byte firmware signature. The largest transaction is 2,432 bytes, which takes about three minutes at the normal sending limits.

Parts go out after reports, signatures, follow-ups and chat, under the same limits.

## What a sender does

- Accept a complete signed transaction as hex. Refuse a partially signed one (PSBT), one with no inputs or outputs, an input with neither a script nor a witness, leftover bytes, or one that's too big.
- Show the transaction ID and where the money goes, and ask before sending. The transaction doesn't state its network, so the person picks it.
- Don't show a fee. It can't be known without the amounts being spent.
- Let the person send again, all of it or chosen parts. Parts keep their contents.

## What a receiver does

- Group parts by sending radio, channel, network, transfer ID and number of parts. Order doesn't matter, and a repeated part changes nothing.
- When all are there, join them, check the transfer ID, and apply the same checks as a sender. Discard the transfer if any fail.
- If two different versions of one part arrive, discard the transfer. Keep at most 20 unfinished transfers, and drop those older than 24 hours.
- Show which parts are missing, so people can ask for them in chat.
- Show the transaction ID in the usual reversed hex, and offer to copy or share the raw hex. A valid layout doesn't mean valid signatures, unspent coins or enough fee. Only the network can tell.
