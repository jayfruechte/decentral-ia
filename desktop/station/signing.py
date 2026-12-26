"""DIA1 draft. No private key, passphrase or unsigned input leaves this process."""

import base64
import hashlib
import io
import re
import secrets
import struct
import time

import qrcode
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import serialization as ser
from cryptography.hazmat.primitives.asymmetric.ed25519 import (
    Ed25519PrivateKey,
    Ed25519PublicKey,
)
from qrcode.image.pure import PyPNGImage

from .protocol import interpret
from . import followups

PORT = 256
FRAME = struct.Struct(">4s32s8sIii32s")
SUFFIX = followups.SUFFIX
MISSING = -2147483648
CONTACT = b"Decentral IA contact v1\0"
PREFIX = "DIA1:"


def public(key):
    return key.public_key().public_bytes_raw()


def fingerprint(pk):
    return hashlib.sha256(pk).hexdigest()[:32]


def check_name(name):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]{0,23}", name):
        raise ValueError(
            "Use a callsign of 1–24 letters, digits, underscores or hyphens."
        )
    return name


def card(key, name):
    content = public(key) + check_name(name).encode()
    return PREFIX + base64.urlsafe_b64encode(
        content + key.sign(CONTACT + content)
    ).decode().rstrip("=")


def read_card(code):
    try:
        if not re.fullmatch(r"DIA1:[A-Za-z0-9_-]{130,160}", code):
            raise ValueError
        data = base64.urlsafe_b64decode(code[len(PREFIX) :] + "===")
        pk, name = data[:32], check_name(data[32:-64].decode("ascii"))
        Ed25519PublicKey.from_public_bytes(pk).verify(data[-64:], CONTACT + data[:-64])
        if base64.urlsafe_b64encode(data).decode().rstrip("=") != code[len(PREFIX) :]:
            raise ValueError
        return pk, name
    except (ValueError, InvalidSignature) as exc:
        raise ValueError("Invalid contact or signature.") from exc


def qr(code):
    out = io.BytesIO()
    qrcode.make(code, image_factory=PyPNGImage, box_size=6).save(out)
    return "data:image/png;base64," + base64.b64encode(out.getvalue()).decode()


def create(name, password):
    check_name(name)
    key = Ed25519PrivateKey.generate()
    return key, encrypt_local(key, password)


def encrypt_local(key, password):
    if not 12 <= len(password) <= 256:
        raise ValueError("Use a passphrase of 12–256 characters.")
    return key.private_bytes(
        ser.Encoding.DER,
        ser.PrivateFormat.PKCS8,
        ser.BestAvailableEncryption(password.encode()),
    )


def unlock(data, password):
    try:
        return ser.load_der_private_key(data, password.encode())
    except (ValueError, TypeError) as exc:
        raise ValueError("Cannot unlock this identity.") from exc


def identifier(pk, nonce):
    return hashlib.sha256(b"DIA1" + pk + nonce).digest()[:16]


def coords(text):
    if followups.parse(text):
        return MISSING, MISSING
    m = re.match(
        r"^#[\w-]+ (NOLOC|-?\d{1,2}\.\d{2,5},-?\d{1,3}\.\d{2,5})(?: \| .+)?\Z", text
    )
    if not m or interpret(text).kind in ("CHAT", "SOS"):
        raise ValueError("Use a report with coordinates or NOLOC to sign.")
    if m[1] == "NOLOC":
        if interpret(text).lat is not None:
            raise ValueError(
                "Remove coordinates from the description when using NOLOC."
            )
        return MISSING, MISSING
    lat, lon = map(float, m[1].split(","))
    if abs(lat) > 90 or abs(lon) > 180:
        raise ValueError("Invalid coordinates.")
    return round(lat * 100000), round(lon * 100000)


def sign(key, text, observed=None, nonce=None):
    if SUFFIX.search(text):
        raise ValueError("Remove the previous report ID before signing.")
    lat, lon = coords(text)
    pk, nonce = public(key), nonce or secrets.token_bytes(8)
    rid = identifier(pk, nonce)
    wire = text + " [D1:" + rid.hex() + "]"
    if len(wire.encode()) > 165:
        raise ValueError("Signed reports allow 127 UTF-8 bytes before the report ID.")
    frame = FRAME.pack(
        b"DIA1",
        pk,
        nonce,
        observed or int(time.time()),
        lat,
        lon,
        hashlib.sha256(wire.encode()).digest(),
    )
    return wire, frame + key.sign(frame + rid)


def verify(blob):
    if not isinstance(blob, bytes) or len(blob) != FRAME.size + 64:
        raise ValueError
    magic, pk, nonce, observed, lat, lon, digest = FRAME.unpack(blob[:-64])
    if magic != b"DIA1" or not observed:
        raise ValueError
    rid = identifier(pk, nonce)
    try:
        Ed25519PublicKey.from_public_bytes(pk).verify(blob[-64:], blob[:-64] + rid)
    except InvalidSignature as exc:
        raise ValueError from exc
    return rid.hex(), pk, observed, (lat, lon), digest


def matches(text, checked):
    rid, pk, observed, point, digest = checked
    m = SUFFIX.search(text)
    if (
        not m
        or m[1] != rid
        or len(text.encode()) > 165
        or hashlib.sha256(text.encode()).digest() != digest
    ):
        return False
    try:
        return coords(text[: m.start()]) == point
    except ValueError:
        return False
