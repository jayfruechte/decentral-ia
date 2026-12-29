"""Writes docs/message-format/member-roles-vectors.json. The keys are thrown away.

Run from desktop/ only when the format changes: every run makes new keys.
"""

import hashlib
import json
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from station import signing as sig
from station.roles import channel_tag, make

WHEN = 1790000000
CHANNEL, OTHER = (hashlib.sha256(t).digest() for t in (b"Made-up channel", b"Another"))
ann, bob = Ed25519PrivateKey.generate(), Ed25519PrivateKey.generate()
member = sig.public(bob)


def frame(rights, when=WHEN, channel=CHANNEL, key=ann, about=member):
    return make(key, about, rights, channel_tag(channel), when).hex()


def flip(text, at):
    raw = bytearray.fromhex(text)
    raw[at] ^= 1
    return raw.hex()


def told(name, frames, role):
    return dict(name=name, frames=frames, role=role)


first, none = frame(5), frame(0, WHEN + 60)
content = dict(
    about="Made-up keys. `role` is what the member does after a reader who chose the organizer gets the frames in order.",
    channelKey=CHANNEL.hex(),
    channel=channel_tag(CHANNEL).hex(),
    organizer=sig.public(ann).hex(),
    member=member.hex(),
    cases=[
        told("Sends and checks reports", [first], 5),
        told("Every role", [frame(7)], 7),
        told("Taken back", [first, none], 0),
        told("The first one sent again after it was taken back", [first, none, first], 0),
        told("They arrive in the other order", [none, first], 0),
        told("A later one replaces the whole role", [first, frame(2, WHEN + 60)], 2),
        told("Same time: only what both give", [frame(3), frame(6)], 2),
        told("Values from a later version are ignored", [frame(0b11111001)], 1),
        told("Only values from a later version", [first, frame(8, WHEN + 60)], 0),
        told("From another channel", [frame(5, channel=OTHER)], 0),
        told("From another channel, after one from this one", [first, frame(0, WHEN + 60, OTHER)], 5),
        told("Signed by someone who isn't the organizer", [frame(5, key=Ed25519PrivateKey.generate())], 0),
        told("About someone else", [frame(5, about=sig.public(Ed25519PrivateKey.generate()))], 0),
    ],
    refused=[
        dict(name="Signature changed", frame=flip(first, 152)),
        dict(name="Role changed", frame=flip(first, 4)),
        dict(name="Channel changed", frame=flip(first, 9)),
        dict(name="Member changed", frame=flip(first, 25)),
        dict(name="Another magic value", frame=flip(first, 3)),
        dict(name="No time", frame=frame(5, 0)),
        dict(name="The organizer names their own key", frame=frame(5, about=sig.public(ann))),
        dict(name="Too short", frame=first[:-2]),
        dict(name="Too long", frame=first + "00"),
    ],
)
path = Path(__file__).resolve().parents[2] / "docs/message-format/member-roles-vectors.json"
path.write_text(json.dumps(content, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
