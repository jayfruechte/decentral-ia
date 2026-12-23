# Decentral IA — Implementation plan

The first deliverable is a real radio report on an offline iPhone map. Build one native Swift app for one private channel. The iPhone owns all state and runs without a server, desktop or live map service. Use the [product specification](Product%20specification.md) for behavior and release boundaries.

## Repository

Use the repository name `decentral-ia`. Keep the build script and open message specification alongside the iPhone source.

- `ios/DecentralIA.xcodeproj` and `ios/DecentralIA/` contain the Swift app, CoreBluetooth radio connection, message handling, identity, SQLite storage, MapLibre Native map, review queue and chat.
- `ios/Resources/` contains the generated Des Moines map package, local styles, fonts, symbols, intersection index and attribution.
- `scripts/build-map` builds those assets from a versioned OpenStreetMap extract before the app build. Record the coverage, source date and license. Respect the [tile usage policy](https://operations.osmfoundation.org/policies/tiles/). Do not bulk-download public map tiles.
- `Tests/` contains encoded packet fixtures, storage and UI tests, and repeatable radio test instructions. Mark all test reports as drills on an isolated private channel.
- `format/SPEC.md` and `format/LICENSE` hold the independently authored Apache-2.0 wire specification and its license. Keep GPL source, copied definitions and implementation excerpts out of this directory.
- `LICENSE`, `CONTRIBUTING.md`, `THIRD_PARTY_NOTICES.md` and `README.md` cover the GPL-3.0 app, contribution rules, dependencies, build steps, radio setup, recovery and map attribution.

## Release sequence

Run each step on [firmware 2.7.26](https://github.com/meshtastic/firmware/releases/tag/v2.7.26.54e0d8d). Record exact radio, firmware, iPhone and iOS versions. Use two iPhones on separate radios plus a third participant using the standard client and a separate radio. Keep Wi-Fi and cellular data off during offline tests. Run 2.8 alpha separately for compatibility. A passing 2.8 run cannot replace a failing baseline test.

### 1. Put a real report on the offline map

Build the map and street index, bundle them and open them with MapLibre Native and SQLite. Connect through CoreBluetooth using the [radio device API](https://meshtastic.org/docs/development/device/client-api/). Have the standard client send `#FIRE 6th & University`. Save the received text, receipt time and local review state. Resolve the intersection against the bundled index and display one pending pin.

In this same step, lock the screen, interrupt Bluetooth, restart the radio and restore connectivity. Test foreground, background, OS termination and force-quit separately. Use [Apple’s Bluetooth restoration guidance](https://developer.apple.com/documentation/technotes/tn3115-bluetooth-state-restoration-app-relaunch-rules). Document cases where reopening the app is necessary. Exercise encoded size boundaries on the radios now, including multibyte text and the private port.

**Pass** when the correctly located pin survives restart without a network request, an ambiguous street enters review, and a locked phone resumes reception after a supported reconnect. Verify the byte counts against received payloads. **Fail** on a missing offline asset, silent disconnection, duplicate pin, truncated message or false delivery claim.

### 2. Exchange readable reports and authenticate their source

Give the two phones independent app key pairs in protected iOS storage. Use a maintained signing implementation with 64-byte signatures. Exchange signed callsign and public-key records by QR. Verify the record and confirm the peer in person. Key contacts and revocation records by public key. Never identify a person by a radio node number.

Specify the text grammar, report ID, byte order, timestamp units, coordinate encoding, explicit absent-location value, signer reference, hash algorithm, signature input and private application port in `format/SPEC.md`. Publish original test vectors. Define how the receiver finds the signer’s public key within the payload budget before claiming App-signed status.

1. Persist the original observation time, ID, selected location and exact UTF-8 report bytes. Send readable text first, including the ID and selected coordinates unless disabled. Accept standard typed commands without requiring app-only fields.
2. Follow with a compact binary companion on the private application port. Sign the report ID, hash of the exact transmitted text bytes, observation time and coordinates or explicit absence. Sign a single unambiguous encoding. The text remains usable on its own.
3. Store matching parts in SQLite and apply them idempotently. Show text immediately as **Unsigned**. Upgrade to **Radio-signed** only with a valid 2.8 firmware signature on the report. Upgrade to **App-signed** only after matching the ID, text hash and coordinates and verifying the companion with the app key. Never infer trust from a callsign, shared channel key or node number.
4. Hold early companions until their text arrives. Reject mismatches without altering the report. Keep authentication independent of local verification. Preserve late or duplicated follow-ups once per ID and check authorship before attaching them. A follow-up cannot change location, review status or authorship.

**Pass** when both iPhones exchange reports and the standard client can read the text and send a manually typed report. Drop, duplicate, reorder and alter companions. Require one usable report and the correct label every time. **Fail** if a companion alone creates a pin, an invalid signature earns a label, or a missing companion blocks display.

### 3. Complete review, chat and the persistent queue

Store observations, source evidence, review decisions, contacts and outbound work separately. Use one SQLite transaction to record each outgoing report and its queued parts. Retain queued work across app restarts. Distinguish a radio handoff from human receipt. If handoff is uncertain, retain the same ID on retry.

Apply adjustable freshness and precision checks. Queue `#FIRE HERE` without reliable location evidence. Respect manual pins and location off. Keep ordinary chat location off by default. Recognize structured unknown categories without converting casual hashtags into pins. Support verification, local decline, duplicate suppression and manual restoration.

**Pass** when both phones can verify or decline independently, an archived copy stays hidden after replay, and a new observation remains visible. Test chat, generic markers, missing positions, location off, manual pins, automatic reconnect, stale-message confirmation and restart mid-send. **Fail** on lost queue state, an unapproved stale transmission, a leaked position or any review action that changes the other phone’s map.

### 4. Test access changes and release readiness

Remove a contact, retire the old private channel key and distribute its replacement privately to retained members. Update the retained radios. Simulate a stolen phone. Have peers revoke its app key, issue a fresh identity on the replacement phone, re-pair contacts by QR and rotate any exposed channel key. Confirm previously received material remains readable. App removal alone cannot enforce radio exclusion.

Repeat the three-person field test. On 2.8, test a changed node number, position broadcasts disabled, valid radio signatures and oversize broadcasts that fall back to unsigned. Verify that a valid app companion still works independently. Confirm the radio interface exposes enough evidence to label a firmware signature. If it does not, leave the source Unsigned unless app verification succeeds and record the compatibility gap.

**Pass** when a removed radio with only the old key cannot read new channel traffic, the revoked key no longer earns contact trust and the replacement identity works offline. Check that unsigned `#SOS` appears prominently as unverified without starting emergency behavior. **Fail** if any release screen implies the app summons help, a lost key retains trust, or release materials omit required notices. Hold public distribution until the licensing review below is complete.

## Payload and airtime tests

Treat **233 bytes** as the maximum application payload. Measure the serialized payload and actual framing for the text and private ports separately. Use the following working targets until confirmed on hardware.

- **Text** targets 165 UTF-8 bytes including metadata. Adding a 66-byte firmware signature gives 231 bytes before any further overhead.
- **Companion** targets 100 encoded bytes before the 64-byte app signature. Adding both signatures gives 230 bytes before any further overhead.
- **Boundaries** include values just below, at and above each target and the hard cap. Check multibyte names, identifiers, fields, port overhead and coordinates. [Firmware signing](https://meshtastic.org/docs/overview/encryption/) can fall back to unsigned. Do not depend on it for app authentication. Shorten optional details or offer linked follow-ups. Never truncate a signature or silently remove essential fields.

On Long Fast, budget about 2.2 seconds per full-size transmission before relays. Two full-size packets would occupy roughly 4.4 seconds at the originating radio. Measure actual airtime and relay load. Start tests at one app packet per 10 seconds and at most six per rolling minute, retries included. These are proposed app limits, subject to stricter radio constraints and field results.

Order eligible sends by report, companion, chat and optional follow-up. Combine compatible details within the byte limit and suppress duplicates. Show delays, retain original timestamps and never send a companion before its own text. Test a burst with a busy radio. Fail if traffic exceeds either limit, delayed work disappears, or a lower priority item jumps an eligible report.

## Publication checks

Release the app under [GPL-3.0](https://www.gnu.org/licenses/gpl-3.0.html), consistent with GPL-3.0 radio code the app may incorporate. Review every dependency and the source distribution obligations. Publish only the project’s independently authored format under [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0). Check both LICENSE files, contribution guidance and third-party notices.

Show [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright) on the offline map and include the applicable data license and redistribution notices. Before public release, document whether the [Apple Developer Program terms](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/) and intended App Store distribution are compatible with GPL-3.0. Treat this as unresolved until reviewed.

Check the app name, icon, repository name and App Store title for third-party marks. Use only descriptive compatibility wording with the [trademark notice](https://meshtastic.org/docs/legal/licensing-and-trademark/). Decentral IA works with Meshtastic® radios. Meshtastic® is a registered trademark of Meshtastic LLC. Decentral IA is not affiliated with or endorsed by Meshtastic.

## Later releases

- Add Android and the desktop station with a browser dashboard on Windows, macOS, Linux, Raspberry Pi and Docker. Verify USB, Bluetooth and LAN support per host, including container restrictions.
- Add shared layers, drawing and measurement, history, filters, custom categories, grouping, expiration, confirmation counts and delegated roles. Send permission changes and shared verifications as signed binary messages. Test separate keys for restricted content and preserve competing offline edits for review.
- Add encrypted backup, QR device pairing and full personal Wi-Fi sync. Test direct station sync and optional encrypted relay delivery between stations online at different times. Verify private notes remain local, replay produces one incident, and remote confirmations stay separate.
- Give signed binary SOS actions first airtime priority. Test per-channel routing, disconnected activation, cancellation, late GPS and the unacknowledged screen. Exercise 30, 60, 120 and repeated 240-second retry intervals. Confirm only a signed acknowledgment from a preselected contact for the active SOS stops retries while it remains active. Reject radio receipts, unsigned replies and unrelated acknowledgments. Verify that only the sender or a designated resolver can close the alert.
