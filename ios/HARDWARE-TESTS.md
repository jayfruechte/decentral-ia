# Tests that need real radios

Nothing here has been done. The simulator and test mesh can't stand in for it. Use a private test channel and mark every report as a drill. Write down radio, firmware (target 2.7.26), iPhone and iOS versions.

## One radio and one iPhone
- [ ] Pair over Bluetooth; reconnect after walking out of range, after a radio restart, and with the phone locked.
- [ ] Relaunch behavior after iOS ends the app, and after you swipe it away.
- [ ] Wi-Fi radio: connect, background the app, come back.
- [ ] Send a report, chat and a signed report. Note whether the radio answers each with `QueueStatus`, and what `res`, `free` and `maxlen` say.
- [ ] Make the radio refuse a message, then tap Try again. The app reuses the packet ID: check the retry really goes out and isn't silently dropped.
- [ ] Turn Bluetooth off mid-send. The message should read "May not have reached the radio".
- [ ] Set hop limit to something other than 3 and confirm sent packets use it.
- [ ] Scan another phone's contact code with the camera.
- [ ] GPS outdoors and indoors, and with Precise Location off.

## Two or more radios
- [ ] A report typed in the standard client appears on the map; `#FIRE 6th & University` pins with its note.
- [ ] `HERE` from a radio with and without a recent position.
- [ ] Byte sizes at 165 (with multibyte letters) and the 152-byte signature arrive whole.
- [ ] Airtime for one report and its signature on Long Fast. Do the 10-second and six-a-minute limits hold up?
- [ ] Lose the signature on purpose: the report stays readable and Unsigned.
- [ ] Desktop app on a second radio: signed reports both ways.
- [ ] Remove a member: change the channel key on the retained radios and confirm the old one reads nothing.
- [ ] Firmware 2.8 alpha, separately: the radio-signed label, and node number changes.

## Before any public release
- [ ] Decide whether GPL-3.0 and Apple's distribution terms are compatible. Still unresolved.
- [ ] Check `THIRD_PARTY_NOTICES.md` against what ships.
- [ ] Check the name, icon and store text for other people's marks.
