# Decentral IA — Product specification

Decentral IA lets people around Des Moines report local conditions over one private radio channel, find those reports on an offline map and decide which ones they trust. The first release is a native iPhone app. It works without internet access, a desktop station or a server.

See the [implementation plan](Implementation%20plan.md) for the release tests.

## First release

A person using a standard radio client types `#FIRE 6th & University`. Decentral IA shows the report immediately. If the bundled street index identifies a single intersection, the recipient sees a pending pin. If the location is unclear, the report waits in the review queue. The recipient can verify or decline it on their own map.

### Map, reports and chat

- Bundle a Des Moines area OpenStreetMap package and street intersection index built ahead of time. Render the map with MapLibre Native. Store reports, decisions, contacts and queued messages locally in SQLite. Use Swift and CoreBluetooth to connect to the radio.
- Show structured reports and ordinary chat on the same private channel. The app formats reports automatically. Standard clients can read and type them. A casual hashtag or a chat reply such as “I saw it too” leaves the map unchanged.
- Support short reports with a category, description and optional location. Standard categories cover fire, road conditions, power, flooding, weather, medical needs, hazards, water, shelter, supplies, communications and general information. Preserve a valid unfamiliar category and use a generic marker when its location is clear.
- Show each new report as **Pending**. The owner can mark it **Verified** by personal judgment with an optional note. No vote is required. **Declined** reports leave the active map and stay in a local archive. Suppress repeat copies until manual restoration. Keep independent observations separate.
- Keep decisions local. Verifying a report leaves its source label unchanged. Count repeated copies of one transmission once. A second transmission from another observer is a separate observation.
- **No emergency service is available in this release.** Never suggest that the app summons help, contacts dispatch or guarantees delivery. Display a manually typed unsigned `#SOS` prominently as **Unverified**. It grants no authority and triggers no automated emergency action.

### Location

For app reports, default to the phone’s current position. A tap on the map replaces it with the incident location. Always write the selected coordinates into the readable text unless location is off. With location off, omit coordinates and never infer a pin from the radio’s position. If a fix is unavailable, the sender can select a point or turn location off. Chat location starts off and can be enabled for the channel or attached once.

Accept coordinates, street names and intersections from standard clients. For `#FIRE HERE`, use a separately available position only if its freshness, precision and association with the report are known. Otherwise queue the report immediately. Never wait for a position broadcast. [Firmware 2.8](https://meshtastic.org/blog/lets-talk-about-2-8/) disables these broadcasts by default and withholds precise positions on public channels.

Apply owner-adjustable age and uncertainty limits to automatic GPS placement. Start with a proposed 60-second age limit. Review ambiguous, missing, stale or imprecise locations before placing a pin. One exception: when street names cross in several towns and exactly one match is near central Des Moines, pin that match and say on the report that the names also cross elsewhere. A manually selected point stays where the sender placed it.

### Source and identity

Target [firmware 2.7.26](https://github.com/meshtastic/firmware/releases/tag/v2.7.26.54e0d8d) as the release baseline. Its broadcasts lack firmware signatures. Test 2.8 alpha only for compatibility. The app creates its own signing key pair locally. Its public key identifies the sender. A callsign is a display name. Never use a radio node number as identity or authority. It changes on upgrade to 2.8.

Exchange signed contact records by QR code and verify them offline. Confirm the contact with the person exchanging the code. A valid signature demonstrates control of a key. The owner decides whether to trust its holder. No central account is required.

Show one source label separately from the review decision.

- **Unsigned** appears immediately on receipt of readable text. The report remains usable without a companion.
- **Radio-signed** requires a verified firmware 2.8 signature on the report. It identifies radio-level signing only.
- **App-signed** requires a valid matching companion under an app public key. It takes precedence over Radio-signed. It never verifies the incident automatically.

### Two messages, one report

Send a self-contained readable report first. Include its report ID, category, concise description and chosen coordinates when enabled. Authentication travels separately. Follow the text with a compact binary companion on a private application port. Sign the hash of the exact text, report ID, observation time and coordinates, including an explicit absence when location is off.

Match both parts in either order. A companion alone creates no pin. A duplicate changes nothing. A missing, invalid or mismatched companion cannot upgrade the source or change the report. Without a valid radio signature, the text stays Unsigned until a valid companion arrives. Optional linked follow-ups can add details without changing the original location, review decision or authorship.

### Channel access and recovery

Everyone holding the channel key can read everything on that channel, including coordinates. App permissions cannot restrict viewing within one channel. A smaller audience requires a separate key. A private application port provides no additional secrecy.

- **Remove a member.** Remove local trust, retire the shared channel key and distribute a fresh key privately to remaining members. Update every retained radio. Removing a contact alone leaves radio access intact. Received messages cannot be recalled.
- **Lose a phone.** Revoke the old identity on contacts’ devices, generate a replacement key pair, exchange fresh signed contacts by QR and rotate any exposed channel key. Notify peers through an independently trusted route. Offline peers must apply the revocation locally. A replacement callsign alone changes nothing.

### Airtime and outgoing queue

Budget roughly 2.2 seconds per full-size packet on Long Fast before relay transmissions. Each relay consumes additional airtime. Treat this as a planning estimate. Enforce limits in encoded bytes. Cap payloads at 233 bytes. Target about 165 bytes of text or 100 bytes of binary content before the 64-byte app signature. A [2.8 firmware signature](https://meshtastic.org/docs/overview/encryption/) adds 66 bytes. Oversize broadcasts can go out without it. Verify framing and airtime on real hardware.

Start with a proposed ceiling of one app transmission per 10 seconds and six in any rolling minute, including retries. Defer further when the radio is busy. Send reports first, then companions, chat and optional follow-ups. Suppress duplicate retries and combine low-value details only when they fit. Show why a message is delayed. Later, SOS takes first priority.

Persist pending work through disconnects and restarts. Preserve original times. Send recent items automatically after reconnection and ask before sending stale ones. Distinguish pending, delayed, failed, sent and uncertain handoff. A radio receipt does not establish human receipt.

## Later releases

### Platforms and collaboration

Add Android and a desktop station with a browser dashboard for Windows, macOS, Linux, Raspberry Pi and Docker. Support USB, Bluetooth and local network radios. Add trusted channels, channel subscriptions, category and geographic filters, distance limits and separate emergency preferences.

Owners may add events, custom categories, commands, icons and colors. Add pins, notes, freehand drawing, polygons, routes, circles, measurements, editable layers and a historical timeline. Grant reporting, annotation, editing and verification rights per member. Protect restricted layers with separate keys. Sign permission changes as binary messages.

Share small edits over the mesh and larger drawings over local Wi-Fi or separately authorized internet links. Preserve conflicting versions with timestamps for owner or authorized editor review. Suggest grouping by time, location and category. Preserve each observation and require approval to group.

Add an accepted but unverified state, category lifetimes and individual expiration overrides. Retain expired incidents in history. Share verifications as signed binary messages. Keep each owner’s decisions independent. Separate trusted, other signed, unsigned and remote confirmation counts. Deduplicate known identities across devices and avoid adding overlapping counts.

### Synchronization

Pair personal devices by QR, support encrypted identity backups and synchronize personal maps, annotations, incidents, settings and decisions over local Wi-Fi. Never restore trust in a revoked key.

Authorized stations can sync directly or use optional self-hosted relays for encrypted delayed delivery. Routine sync carries incident location, category, description, timestamps and confirmation counts. Exclude raw chat, reporter identities, private notes and separate radio positions. Apply separate permissions to layer transfers. Continue locally during outages and reconcile on reconnection.

### Distress signals

Send signed binary SOS actions to preselected emergency channels. Each channel controls internet relay separately. Never forward a restricted copy through another channel. If disconnected, show **SOS NOT SENT**, retry connection and send on reconnection unless canceled. Send immediately without waiting for GPS. With location enabled, label the age of the last known fix or send without one. Update the same active SOS when a fresh fix arrives. Respect manual pins and location off.

Give SOS first priority. Propose retries after 30, 60, 120 and then 240 seconds between attempts, continuing at 240-second intervals subject to airtime limits. Show **No acknowledgment yet** with the last attempt and next retry. Never imply help is coming.

Only a valid signed acknowledgment for that SOS from a contact chosen in advance stops automatic retries while the alert remains active. Radio receipts, unsigned replies and other signatures never qualify. Keep acknowledged alerts active until the sender or a designated trusted resolver signs a resolution. SOS never expires automatically. An unsigned typed `#SOS` remains prominent and unverified, with no privileged effects.

## Publication

Release the app under [GPL-3.0](https://www.gnu.org/licenses/gpl-3.0.html). Publish the project’s independently written message format under [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0), without copied GPL material. Include separate license files, contribution guidance, third-party notices and visible [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright) attribution. Check App Store distribution terms against the GPL before public release.

Use Decentral IA for the product and store listing. Keep the radio project’s name and marks out of the app name, icon, repository name and App Store title. Decentral IA works with Meshtastic® radios. [Meshtastic® is a registered trademark of Meshtastic LLC](https://meshtastic.org/docs/legal/licensing-and-trademark/). Decentral IA is not affiliated with or endorsed by Meshtastic.
