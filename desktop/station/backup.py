"""Local DIABACK1 file exchange. No unencrypted key crosses the HTTP API."""

import base64
import secrets
import struct
import unicodedata

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC

from . import signing

HEADER = struct.Struct(">8sI16s12s")
MAGIC = b"DIABACK1"
ROUNDS = 600_000
BAD_FILE = "Invalid or damaged Decentral IA identity file."


def cipher(password, rounds, salt):
    normalized = unicodedata.normalize("NFC", password)
    if not 12 <= len(normalized) <= 256:
        raise ValueError("Use 12–256 characters for the backup passphrase.")
    kdf = PBKDF2HMAC(algorithm=hashes.SHA256(), length=32, salt=salt, iterations=rounds)
    return AESGCM(kdf.derive(normalized.encode()))


def seal(key, name, password):
    salt, nonce = secrets.token_bytes(16), secrets.token_bytes(12)
    header = HEADER.pack(MAGIC, ROUNDS, salt, nonce)
    contents = key.private_bytes_raw() + signing.check_name(name).encode("ascii")
    return header + cipher(password, ROUNDS, salt).encrypt(nonce, contents, header)


def unseal(data, password):
    if not 89 <= len(data) <= 112:
        raise ValueError(BAD_FILE)
    magic, rounds, salt, nonce = HEADER.unpack_from(data)
    if magic != MAGIC or not ROUNDS <= rounds <= 5_000_000:
        raise ValueError(BAD_FILE)
    try:
        plain = cipher(password, rounds, salt).decrypt(nonce, data[40:], data[:40])
    except InvalidTag as exc:
        raise ValueError("Wrong backup passphrase or damaged file.") from exc
    try:
        name = signing.check_name(plain[32:].decode("ascii"))
    except ValueError as exc:
        raise ValueError(BAD_FILE) from exc
    return signing.Ed25519PrivateKey.from_private_bytes(plain[:32]), name


def export_file(contacts, current, password, backup_password):
    row = contacts.db.execute("select card,encrypted from identity").fetchone()
    if not row:
        raise ValueError("Create an identity first.")
    pk, name = signing.read_card(row[0])
    key = signing.unlock(row[1], password)
    if signing.public(key) != pk or pk.hex() != current:
        raise ValueError("Identity changed. Reopen Contacts.")
    return {"file": base64.b64encode(seal(key, name, backup_password)).decode("ascii")}


def restore(
    contacts,
    action,
    encoded,
    backup_password,
    current,
    expected,
    password,
    confirmation,
):
    if len(encoded) > 152:
        raise ValueError(BAD_FILE)
    try:
        data = base64.b64decode(encoded, validate=True)
    except ValueError as exc:
        raise ValueError(BAD_FILE) from exc
    key, name = unseal(data, backup_password)
    pk = signing.public(key).hex()
    db = contacts.db
    if db.execute("select 1 from contacts where pk=? and revoked=1", (pk,)).fetchone():
        raise ValueError("This key is revoked in this workspace.")
    old = db.execute("select card from identity").fetchone()
    old_pk = signing.read_card(old[0])[0].hex() if old else ""
    if old_pk == pk:
        raise ValueError("This is already your current identity.")
    if old_pk != current:
        raise ValueError("Identity changed. Reopen Contacts.")
    if action == "inspect":
        return dict(pk=pk, name=name)
    if (
        action != "restore"
        or not expected
        or expected != pk
        or confirmation != "RESTORE"
    ):
        raise ValueError("Review the public key and confirm restoration.")
    if contacts.key is not None:
        raise ValueError("Lock signing before restoring.")
    encrypted = signing.encrypt_local(key, password)
    if old:
        contacts.retire(old_pk)
    db.execute(
        "insert or replace into identity values(1,?,?)",
        (signing.card(key, name), encrypted),
    )
    contacts.key = key
    return contacts.info()
