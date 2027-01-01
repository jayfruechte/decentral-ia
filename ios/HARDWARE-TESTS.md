# Tests that need real radios

Nothing here has been done. The simulator and test mesh can't stand in for it. Use a private test channel and mark every report as a drill. Write down radio, firmware (target 2.7.26), iPhone and iOS versions.

## One radio and one iPhone
- [ ] Pair over Bluetooth; reconnect after walking out of range, after a radio restart, and with the phone locked.
- [ ] With the radio connected in the Meshtastic app, search here. It's listed as "In use". Swipe Meshtastic closed: the label changes within a few seconds, and it connects.
- [ ] Search with the radio off. After 15 seconds the app says what to check. Turn the radio on: it appears without searching again.
- [ ] Relaunch behavior after iOS ends the app, and after you swipe it away.
- [ ] Wi-Fi radio: connect, background the app, come back.
- [ ] Send a report, chat and a signed report. Note whether the radio answers each with `QueueStatus`, and what `res`, `free` and `maxlen` say.
- [ ] Make the radio refuse a message, then tap Try again. The app reuses the packet ID: check the retry really goes out and isn't silently dropped.
- [ ] Turn Bluetooth off mid-send. The message should read "May not have reached the radio".
- [ ] Set hop limit to something other than 3 and confirm sent packets use it.
- [ ] Scan another phone's contact code with the camera.
- [ ] GPS outdoors and indoors, and with Precise Location off.
- [ ] Back up your identity to Files, and open it with the desktop app. Then back up on the desktop and open that on the iPhone. Use a throwaway identity.
- [ ] After an iPhone restart, before the first unlock and after it: the identity is still there.
- [ ] Queue a signed report with the radio off, replace your key, then turn the radio on. The report must not go out.

## Two iPhones, no radio
- [ ] AirDrop a reports file and a `.diamap` file. Each opens Decentral IA directly.

## Your own desktop station
- [ ] Sync a real iPhone over real Wi-Fi: allow the local network when asked, scan the code with the camera, then Sync now again later.
- [ ] Say no to the local network first: the message says how to fix it.
- [ ] The packaged Mac app: allow incoming connections when macOS asks. Try saying no as well.
- [ ] Lock the phone or leave the app mid-sync, then sync again: nothing is lost.

## Two or more radios
- [ ] A report typed in the standard client appears on the map; `#FIRE 6th & University` pins with its note.
- [ ] `HERE` from a radio with and without a recent position.
- [ ] Byte sizes at 165 (with multibyte letters) and the 152-byte signature arrive whole.
- [ ] Airtime for one report and its signature on Long Fast. Do the 10-second and six-a-minute limits hold up?
- [ ] Lose the signature on purpose: the report stays readable and Unsigned.
- [ ] Desktop app on a second radio: signed reports both ways.
- [ ] Desktop app with a busy or slow radio: an answer after eight seconds still settles the report, and a full queue shows "Radio busy" and later clears.
- [ ] A long text with emoji from the standard client, near the size limit: it arrives whole, or shows a damaged character at the end. It must not vanish.
- [ ] Remove a member: change the channel key on the retained radios and confirm the old one reads nothing.
- [ ] Coverage: messages saved while the phone was away must not color the square you're in now. Test a radio that doesn't know the time as well.
- [ ] Coverage: a message passed on by a third radio shows as "Only through another radio".
- [ ] A signed testnet or signet transaction arrives whole over three parts. Lose one part on purpose, then resend just that one. Copy it out and compare every character. Note the airtime.
- [ ] Antennas on the map: a radio with a fixed exact position, one with an approximate position, one that moves and one that shares none. After reconnecting, an approximate one must never look exact.
- [ ] An update that arrives before its report attaches once the report is resent.
- [ ] Firmware 2.8 alpha, separately: the radio-signed label, and node number changes.

## Before any public release
- [ ] Decide whether GPL-3.0 and Apple's distribution terms are compatible. Still unresolved.
- [ ] Check `THIRD_PARTY_NOTICES.md` against what ships.
- [ ] Check Apple's rules for apps that handle cryptocurrency against the Bitcoin relay.
- [ ] Check the name, icon and store text for other people's marks.

## Weather alerts (experimental)
Needs a computer or Raspberry Pi with a USB radio receiver, a 162 MHz antenna and a Meshtastic radio: see [raspberry-pi.md](../docs/raspberry-pi.md).

- [ ] The station decodes the weekly test, usually Wednesday around 11 AM or 7 PM, and doesn't send it.
- [ ] The weather radio still decodes while the LoRa radio next to it is sending.
- [ ] A real watch or warning reaches the iPhone, with the right counties and end time. Note how long it took.
- [ ] Unplugging the receiver shows a problem on the station within a minute.
- [ ] After a restart without internet, the station warns about its clock and still sends.
