**This is a beta. It can't summon help, and it hasn't been tested with real radios.** In an emergency, call your local emergency number.

## New
- **Maps of anywhere.** Make one with the [map maker](https://jayfruechte.github.io/decentral-ia/maps/), then add it under **Maps**. Zoom out for a plain outline of the world.
- **Known antennas.** Choose **Antennas**, then **Get the public list**, to see Meshtastic radios around the world that meshmap.net lists. Maps you make can carry them too. They show as purple rings, apart from the radios on your own mesh.
- **Group roles**, and a Docker version for a Linux server that stays on.

## Which file
| Computer | File |
|---|---|
| Mac with an Apple chip | `Decentral-IA-macOS-arm64.zip` |
| Mac with an Intel chip | `Decentral-IA-macOS-x86_64.zip` |
| Windows 10 or 11 | `Decentral-IA-Windows-x64.zip` |
| Ubuntu 24.04 | `Decentral-IA-Linux-x64.tar.gz` |

**Intel Macs:** this build starts and works in our checks, but we couldn't confirm that the map draws in its window. If the map stays blank, please [tell us](https://github.com/jayfruechte/decentral-ia/issues/new). Meanwhile, start it with `--browser` to use it in Chrome.

## Opening it the first time
Apple and Microsoft haven't checked these builds, so your computer will object.

- **Mac:** open it once, then go to System Settings, Privacy & Security, and choose **Open Anyway**.
- **Windows:** unzip it and keep the folder together. Choose **More info**, then **Run anyway**.
- **Linux:** unpack it and run `./'Decentral IA'` from a terminal.

To look around with made-up reports, start it with `--demo`. The [desktop guide](https://github.com/jayfruechte/decentral-ia/blob/main/desktop/README.md) has the rest.
