# A Raspberry Pi weather station (experimental)

Hears NOAA Weather Radio, decodes alerts, and passes them to phones over your mesh, with or without internet.

**These steps haven't been tried on a real Raspberry Pi yet.** Never rely on this as your only warning.

## What you need
- Raspberry Pi 4 or 5 with 64-bit Raspberry Pi OS.
- **To hear alerts:** an RTL-SDR USB receiver, and an antenna for 162 MHz. A LoRa antenna won't work for this. Des Moines is on 162.550 MHz.
- **To reach phones:** a Meshtastic radio on a USB cable, with its own LoRa antenna attached before it's powered on.
- **At the other end:** each phone needs its own Meshtastic radio on the same private channel. iPhones can't hear LoRa by themselves.

Keep the two antennas a few feet apart, so the LoRa radio doesn't drown out the weather radio.

## Set it up
    sudo apt install git python3-venv nodejs npm rtl-sdr multimon-ng
    sudo usermod -aG dialout,plugdev $USER
    git clone https://github.com/jayfruechte/decentral-ia && cd decentral-ia/desktop
    python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
    npm --prefix web ci && npm --prefix web run build

The web page needs Node 20.19 or newer. If the Pi's is older, build on another computer and copy `web/dist` over. Restart the Pi, then check the receiver:

    timeout 20 rtl_fm -f 162.550M -M fm -s 22050 - | wc -c

It should print about 800,000. If it prints 0, the receiver isn't working.

Find the Meshtastic radio with `ls /dev/serial/by-id/` and start the station with that name:

    .venv/bin/python run.py --browser --port 8080 --channel 1 --radio usb:/dev/serial/by-id/NAME

Use your private channel's number.

A LoRa board on the Pi's pins, running Meshtastic's own `meshtasticd`, should work with `--radio tcp:localhost`.

## Open it
The page only answers on the Pi itself, on purpose. From your computer, make a private tunnel and open http://localhost:8080:

    ssh -L 8080:localhost:8080 pi@raspberrypi.local

Open **Weather**, turn on listening, and wait for the weekly test, usually Wednesday around 11 AM or 7 PM. Once you've seen it decoded, turn on sending.

## Keep it running
Save this as `~/.config/systemd/user/decentral-ia.service`, with your radio's name and channel:

    [Unit]
    Description=Decentral IA

    [Service]
    WorkingDirectory=%h/decentral-ia/desktop
    ExecStart=%h/decentral-ia/desktop/.venv/bin/python run.py --browser --port 8080 --channel 1 --radio usb:/dev/serial/by-id/NAME
    Restart=always
    RestartSec=5

    [Install]
    WantedBy=default.target

Then:

    sudo loginctl enable-linger $USER
    systemctl --user enable --now decentral-ia

A Pi keeps time from the internet. With no internet after a power cut its clock can be wrong. Alerts still go out with the right end time, and the app warns you about the clock. A clock battery fixes that.
