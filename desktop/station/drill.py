"""Explicit, temporary Wi-Fi simulation for a phone without a radio."""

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


class PhoneDrill:
    def __init__(self, address):
        ip = ipaddress.IPv4Address(
            testmesh.own_address() if address == "auto" else address
        )
        if not any(ip in net for net in NETWORKS):
            raise ValueError("Choose this computer's private Wi-Fi IPv4 address.")
        self.host = str(ip)
        self.mesh = testmesh.Mesh()
        self.listener = socket.socket()
        self.listener.bind((self.host, 4403))
        self.listener.listen(4)
        threading.Thread(target=self.listen, daemon=True).start()

    def listen(self):
        while True:
            conn, (address, _) = self.listener.accept()
            if self.count() >= 8 or not any(
                ipaddress.ip_address(address) in n for n in NETWORKS
            ):
                conn.close()
                continue
            threading.Thread(
                target=testmesh.serve, args=(self.mesh, conn, address), daemon=True
            ).start()

    def count(self):
        with self.mesh.lock:
            return sum(1 for r in self.mesh.radios if r.ip != self.host and r.ready)
