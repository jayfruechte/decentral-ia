import json
from pathlib import Path
import secrets
import unicodedata

from fastapi.testclient import TestClient
import pytest

from station import backup, signing
from station.api import make_app


def test_swift_fixture():
    path = (
        Path(__file__).resolve().parents[2]
        / "docs/message-format/identity-backup-vector.json"
    )
    if not path.exists():
        pytest.skip("Shared vector is on the #29 branch")
    vector = json.loads(path.read_text(encoding="utf8"))
    key, name = backup.unseal(
        bytes.fromhex(vector["file_hex"]), vector["passphrase_typed"]
    )
    assert (
        name == vector["callsign"]
        and signing.public(key).hex() == vector["public_key_hex"]
    )


def test_format():
    key, _ = signing.create("Test", secrets.token_hex(16))
    password = " å-" + secrets.token_hex(12) + " "
    data = backup.seal(key, "Test", password)
    assert len(data) == 92 and data != backup.seal(key, "Test", password)
    opened, name = backup.unseal(data, unicodedata.normalize("NFD", password))
    assert signing.public(key) == signing.public(opened) and name == "Test"
    for invalid in [
        data[:88],
        data + bytes(30),
        bytes(8) + data[8:],
        data[:8] + bytes(4) + data[12:],
        data[:8] + (5000001).to_bytes(4, "big") + data[12:],
    ]:
        with pytest.raises(ValueError, match="Invalid"):
            backup.unseal(invalid, password)
    with pytest.raises(ValueError, match="Wrong"):
        backup.unseal(data, password.strip())
    with pytest.raises(ValueError, match="Wrong"):
        backup.unseal(data[:-1] + bytes([data[-1] ^ 1]), password)


def client(path, demo=False):
    return TestClient(
        make_app(path, demo=demo),
        base_url="http://localhost",
        headers={"x-decentral": "1"},
    )


def test_switch_backup(tmp_path):
    credentials = secrets.token_hex(16)
    secret = secrets.token_hex(16)
    path = tmp_path / "target"
    endpoint = "/api/identity-file"
    with client(tmp_path / "source") as a:
        source = a.post(
            "/api/contacts",
            json=dict(action="create", name="Station", password=credentials),
        ).json()
        send = dict(
            action="export",
            password="wrong",
            current=source["pk"],
            backup_password=secret,
        )
        assert a.post(endpoint, json=send).status_code == 400
        send.update(password=credentials)
        file = a.post(endpoint, json=send).json()["file"]
    with client(path) as b:
        target = b.post(
            "/api/contacts",
            json=dict(action="create", name="Other", password=credentials),
        ).json()
        args = dict(
            action="inspect", file=file, backup_password=secret, current=target["pk"]
        )
        assert b.post(endpoint, json=args).json() == dict(
            name="Station", pk=source["pk"]
        )
        args.update(action="restore", expected=source["pk"], password=credentials)
        b.post("/api/contacts", json={"action": "lock"})
        assert b.post(endpoint, json=args).status_code == 400
        args.update(confirmation="RESTORE", expected=target["pk"])
        assert b.post(endpoint, json=args).status_code == 400
        args.update(expected=source["pk"])
        info = b.post(endpoint, json=args).json()
        assert info["pk"] == source["pk"] and info["contacts"][0]["revoked"]
    with client(path) as b:
        assert (
            b.post(
                "/api/contacts", json=dict(action="unlock", password=credentials)
            ).json()["pk"]
            == source["pk"]
        )
    with client(tmp_path / "revoked") as c:
        c.post(
            "/api/contacts",
            json=dict(action="confirm", pk=source["pk"], code=source["code"]),
        )
        c.post("/api/contacts", json=dict(action="revoke", pk=source["pk"]))
        args.update(current="")
        assert "revoked" in c.post(endpoint, json=args).json()["detail"]
    with client(":memory:", True) as demo:
        assert demo.post(endpoint, json=args).status_code == 400
