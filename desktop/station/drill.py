"""Explicit, temporary Wi-Fi simulation for a phone without a radio."""

from contextlib import suppress
import ipaddress
import socket
import sys
import threading
from pathlib import Path

if not getattr(sys, "frozen", False):
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "testmesh"))
import testmesh

NETWORKS = [
    ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")
]


own_address = testmesh.own_address


class PhoneDrill:
    PORT = 4403
    MAX_PEERS = 8

    def __init__(self, address):
        ip = ipaddress.IPv4Address(
            testmesh.own_address() if address == "auto" else address
        )
        if not any(ip in net for net in NETWORKS):
            raise ValueError("Choose this computer's private Wi-Fi IPv4 address.")
        self.host = str(ip)
        self.mesh = testmesh.Mesh()
        self._lock = threading.Lock()
        self._connections = {}
        self._closed = False
        self.listener = socket.socket()
        try:
            self.listener.bind((self.host, self.PORT))
            self.listener.listen(4)
            self.listener.settimeout(0.5)
            self._thread = threading.Thread(target=self.listen, daemon=True)
            self._thread.start()
        except Exception:
            self.listener.close()
            raise

    def _reserve(self, conn, address):
        # Limit connections before the handshake. Keep a separate slot for the
        # station so it can reconnect even when all remote places are taken.
        if not any(ipaddress.ip_address(address) in n for n in NETWORKS):
            return False
        local = address == self.host
        with self._lock:
            limit = 1 if local else self.MAX_PEERS
            if (
                self._closed
                or sum(v == local for v in self._connections.values()) >= limit
            ):
                return False
            self._connections[conn] = local
            return True

    def _serve(self, conn, address):
        try:
            testmesh.serve(self.mesh, conn, address)
        except OSError:
            # Closing the station can interrupt connection setup.
            pass
        finally:
            conn.close()
            with self._lock:
                self._connections.pop(conn, None)

    def listen(self):
        while True:
            try:
                conn, (address, _) = self.listener.accept()
            except TimeoutError:
                continue
            except OSError:
                return
            if not self._reserve(conn, address):
                conn.close()
                continue
            threading.Thread(
                target=self._serve, args=(conn, address), daemon=True
            ).start()

    def close(self):
        # No mesh lock here: a connected client may be waiting on socket I/O.
        with self._lock:
            self._closed = True
            connections = list(self._connections)
        self.listener.close()
        for conn in connections:
            with suppress(OSError):
                conn.shutdown(socket.SHUT_RDWR)
            conn.close()
        self._thread.join(timeout=2)

    def count(self):
        with self.mesh.lock:
            return sum(1 for r in self.mesh.radios if r.ip != self.host and r.ready)
