"""No LAN listener or physical device is needed for these checks."""

import ipaddress
import socket
import time

import pytest
from fastapi.testclient import TestClient

from station import drill
from station.api import make_app


@pytest.fixture
def loopback(monkeypatch):
    monkeypatch.setattr(drill, "NETWORKS", [ipaddress.ip_network("127.0.0.0/8")])
    monkeypatch.setattr(drill.PhoneDrill, "PORT", 0)
    host = drill.PhoneDrill("127.0.0.1")
    try:
        yield host
    finally:
        host.close()


@pytest.mark.parametrize("address", ["0.0.0.0", "127.0.0.1", "192.0.2.1", "::1"])
def test_reject_non_private_bind(address):
    with pytest.raises(ValueError):
        drill.PhoneDrill(address)


def test_pending_peers_cannot_take_the_local_slot(loopback):
    for _ in range(loopback.MAX_PEERS):
        assert loopback._reserve(socket.socket(), "127.0.0.2")
    with socket.socket() as extra:
        assert not loopback._reserve(extra, "127.0.0.2")
        assert not loopback._reserve(extra, "192.0.2.1")
    assert loopback._reserve(socket.socket(), loopback.host)
    assert loopback.count() == 0  # None has completed the handshake.


def test_shutdown_disconnects_idle_client(loopback, monkeypatch):
    # Don't start the radio adapter, which normally expects fixed port 4403.
    monkeypatch.setattr("station.api.Radio.start", lambda self: None)
    app = make_app(":memory:", test_mesh=True, drill=loopback)
    with socket.socket() as connection:
        connection.settimeout(3)
        with TestClient(app):
            connection.connect(loopback.listener.getsockname())
            for _ in range(100):
                with loopback._lock:
                    if loopback._connections:
                        break
                time.sleep(0.01)
            else:
                pytest.fail("Loopback client was never accepted")
        assert not loopback._thread.is_alive()
        assert loopback.listener.fileno() == -1
        try:
            assert connection.recv(1) == b""
        except ConnectionResetError:
            pass
        assert not loopback._reserve(connection, loopback.host)
