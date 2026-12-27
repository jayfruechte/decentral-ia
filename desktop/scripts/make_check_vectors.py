"""Writes docs/message-format/shared-checks-vectors.json. The keys are thrown away.

Run from desktop/ only when the format changes: every run makes new keys.
"""

import json
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from station import signing as sig
from station.checks import make

NODE, NUMBER, WHEN = 0x0A0B0C0D, 0x11223344, 1790000000
PACKET = f"{NODE}/{NUMBER}"

ann, reporter = Ed25519PrivateKey.generate(), Ed25519PrivateKey.generate()
plain = "#ROAD 41.60000,-93.62500 | Árbol caído, one lane open"
signed, companion = sig.sign(reporter, "#FIRE 41.59000,-93.63000 | Garage fire", WHEN - 60)


def frame(key, text, checked, when):
    return make(key, text, PACKET, checked, when).hex()


def flip(text, at):
    raw = bytearray.fromhex(text)
    raw[at] ^= 1
    return raw.hex()


def told(name, frames, checked, report="plain"):
    return dict(name=name, report=report, frames=frames, checked=checked)


yes, no = frame(ann, plain, 1, WHEN), frame(ann, plain, 0, WHEN + 60)
content = dict(
    about="Made-up reports. `checked` is what a reader shows after getting the frames in order, before or after the report.",
    checker=sig.public(ann).hex(),
    reports=dict(
        plain=dict(text=plain, radio=NODE, packet=NUMBER),
        signed=dict(text=signed, radio=NODE, packet=NUMBER, companion=companion.hex()),
    ),
    cases=[
        told("Checked", [yes], True),
        told("Taken back", [yes, no], False),
        told("The first one sent again after it was taken back", [yes, no, yes], False),
        told("They arrive in the other order", [no, yes], False),
        told("Same time: taking it back wins", [yes, frame(ann, plain, 0, WHEN)], False),
        told("Checked again later", [yes, no, frame(ann, plain, 1, WHEN + 120)], True),
        told("Someone typed the same words in another message", [make(ann, plain, f"{NODE}/{NUMBER + 1}", 1, WHEN).hex()], False),
        told("Different text", [frame(ann, plain + ".", 1, WHEN)], False),
        told("A signed report, named by its text alone", [frame(ann, signed, 1, WHEN)], True, "signed"),
        told("Whoever signed the report says they checked it", [frame(reporter, signed, 1, WHEN)], False, "signed"),
    ],
    refused=[
        dict(name="Signature changed", frame=flip(yes, 144)),
        dict(name="Time changed", frame=flip(yes, 8)),
        dict(name="Another magic value", frame=flip(yes, 3)),
        dict(name="Neither 0 nor 1", frame=frame(ann, plain, 2, WHEN)),
        dict(name="No time", frame=frame(ann, plain, 1, 0)),
        dict(name="A radio without a packet number", frame=make(ann, plain, f"{NODE}/0", 1, WHEN).hex()),
        dict(name="Too short", frame=yes[:-2]),
        dict(name="Too long", frame=yes + "00"),
    ],
)
path = Path(__file__).resolve().parents[2] / "docs/message-format/shared-checks-vectors.json"
path.write_text(json.dumps(content, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
