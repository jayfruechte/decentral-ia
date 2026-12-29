import hashlib
import time
from collections import deque
from threading import Event, RLock, Thread

from google.protobuf.unknown_fields import UnknownFieldSet
from .signing import PORT
from .coverage import Coverage


def radio_signed(packet):
    # Current Python library may retain firmware 2.8 field 22 as unknown.
    raw = packet.get("raw")
    if raw is None:
        return False
    if hasattr(raw, "xeddsa_signed"):
        return raw.xeddsa_signed is True
    flags = [
        f.data
        for f in UnknownFieldSet(raw)
        if f.field_number == 22 and f.wire_type == 0
    ]
    return flags == [1]


def timestamp(value, fallback):
    return (
        value
        if isinstance(value, (float, int)) and 1700000000 < value < time.time() + 300
        else fallback
    )


class QueueObserver:
    """Observe the pinned Python library's queue callback, including inline replies."""

    def __init__(self, *args, **kwargs):
        self.full_since = None
        self.answers = deque(maxlen=64)
        self.answer_lock = RLock()
        super().__init__(*args, **kwargs)

    def _handleQueueStatusFromRadio(self, status):
        with self.answer_lock:
            super()._handleQueueStatusFromRadio(status)
            self.full_since = None if status.free else time.monotonic()
            if status.mesh_packet_id:
                self.answers.append((status.mesh_packet_id, status.res))

    def _queueHasFreeSpace(self):
        # The library polls this inside sendData too. A stale zero otherwise
        # blocks forever when firmware sends no unsolicited queue updates.
        with self.answer_lock:
            if super()._queueHasFreeSpace():
                self.full_since = None
                return True
            now = time.monotonic()
            if self.full_since is None:
                self.full_since = now
            if now - self.full_since < 30:
                return False
            # Unknown capacity, just like startup. A send still requires a
            # matching reply. Never retransmit an uncertain packet here.
            self.queueStatus = None
            self.full_since = None
            return True


def connect(uri, *, mesh_port=None):
    kind, address = uri.split(":", 1)
    if kind == "usb":
        from meshtastic.serial_interface import SerialInterface

        class ObservedSerialInterface(QueueObserver, SerialInterface):
            pass

        return ObservedSerialInterface(devPath=address, timeout=20)
    if kind == "tcp":
        from meshtastic.tcp_interface import TCPInterface

        class ObservedTCPInterface(QueueObserver, TCPInterface):
            pass

        if mesh_port is not None:
            if address != "127.0.0.1":
                raise ValueError("Loopback only")
            return ObservedTCPInterface(address, portNumber=mesh_port, timeout=20)
        return ObservedTCPInterface(address, timeout=20)
    if kind == "ble":
        from meshtastic.ble_interface import BLEInterface

        class ObservedBLEInterface(QueueObserver, BLEInterface):
            pass

        return ObservedBLEInterface(address, timeout=20)
    raise ValueError("Use usb:, tcp: or ble:")


class Radio:
    def __init__(self, store, uri, channel, test_mesh=False, *, mesh_port=None):
        self.mesh_port = mesh_port
        self.test_mesh = test_mesh
        self.coverage = Coverage(
            store, bool(uri and uri.startswith(("ble:", "usb:")) and not test_mesh)
        )
        self.ready_at = None
        self.store, self.uri, self.channel = store, uri, channel
        self.status = "Connecting" if uri else "Local only"
        self.stop = Event()
        self.lost = Event()
        self.device = None

        self.positions = {}
        self._lock = RLock()
        self._early = deque(maxlen=64)

    def _incoming(self, packet, interface):
        # Radio libraries can deliver buffered packets before connect() returns.
        # Wait for the private channel check, then replay this interface only.
        with self._lock:
            if self.device is None:
                self._early.append((packet, interface))
            else:
                self.receive(packet, interface)

    def _activate(self, device):
        with self._lock:
            self.positions.clear()
            self.ready_at = time.monotonic()
            self.device = device
            while self._early:
                self.receive(*self._early.popleft())

    def receive(self, packet, interface):
        if interface is not self.device or packet.get("channel", 0) != self.channel:
            return
        sender = packet.get("from")
        if (
            not isinstance(sender, int)
            or not sender
            or sender == interface.localNode.nodeNum
            or packet.get("to") != 0xFFFFFFFF
        ):
            return
        now = time.time()
        if (
            self.ready_at is not None
            and interface.localNode.nodeNum
            and not self.lost.is_set()
        ):
            self.coverage.record(
                packet, interface, now, time.monotonic() - self.ready_at
            )
        d = packet.get("decoded", {})
        if d.get("emoji"):
            return
        heard = timestamp(packet.get("rxTime"), now)
        if d.get("portnum") in ("PRIVATE_APP", PORT):
            self.store.companion(sender, d.get("payload"))
            self.store.relay.receive(sender, d.get("payload"), heard)
            self.store.checks.receive(d.get("payload"), heard)
            self.store.roles.receive(d.get("payload"), heard)
            return
        if d.get("portnum") == "POSITION_APP":
            pos = d.get("position", {})
            bits = pos.get("precisionBits", 0)
            lon = pos.get("longitudeI")
            lat = pos.get("latitudeI")
            if (
                not all(isinstance(i, int) for i in (lon, lat, bits))
                or abs(lat) > 900000000
                or abs(lon) > 1800000000
            ):
                return
            measured = timestamp(
                pos.get("timestamp") or pos.get("time") or packet.get("rxTime"), None
            )
            if (
                (lon == lat == 0)
                or measured is None
                or abs(now - measured) > self.store.limits[0]
            ):
                return
            if sender in self.positions and measured < self.positions[sender][2]:
                return
            accuracy = (
                2 ** (32 - bits) * 111320 / 2e7 if 1 <= bits <= 32 else float("inf")
            )
            if accuracy > self.store.limits[1]:
                self.positions.pop(sender, None)
                return
            self.positions[sender] = (lon / 1e7, lat / 1e7, measured, accuracy)
            self.store.place_here(sender, *self.positions[sender])
            return
        if d.get("portnum", "TEXT_MESSAGE_APP") not in (
            "TEXT_MESSAGE_APP",
            "ALERT_APP",
        ):
            return
        if "payload" in d:
            payload = d["payload"]
            if not isinstance(payload, (bytes, bytearray)) or len(payload) > 233:
                return
            text = payload.decode("utf-8", errors="replace")
            damaged = bytes(payload) if text.encode() != payload else None
        else:
            text = d.get("text")
            if not isinstance(text, str) or len(text.encode()) > 233:
                return
            damaged = None
        if not text.strip():
            return
        ref = f"{sender}/{packet['id']}" if packet.get("id") else None
        self.store.add(
            text,
            "Mesh",
            ref,
            now=heard,
            radio_signed=radio_signed(packet),
            damaged=damaged,
        )
        if (
            sender in self.positions
            and abs(now - self.positions[sender][2]) <= self.store.limits[0]
        ):
            self.store.place_here(sender, *self.positions[sender])

    def disconnected(self, interface):
        if self.device is interface:
            self.lost.set()

    def settle(self):
        device = self.device
        with device.answer_lock:
            answers = list(device.answers)
            device.answers.clear()
        for pid, result in answers:
            self.store.settle(pid, result)
            self.store.checks.settle(pid, result)
            self.store.roles.settle(pid, result)
            self.store.relay.settle(pid, result)

    def handoff(self, payload, timeout=8):
        self.sent_ref = None
        device = self.device
        self.settle()
        packet = (
            device.sendData(payload, portNum=PORT, channelIndex=self.channel)
            if isinstance(payload, bytes)
            else device.sendText(payload, channelIndex=self.channel)
        )
        node = getattr(getattr(device, "localNode", None), "nodeNum", None)
        if node and packet and packet.id and isinstance(payload, str):
            self.sent_ref = f"{node}/{packet.id}"
        if self.test_mesh:
            return "Simulated"
        if not packet or not packet.id:
            return "Uncertain"
        deadline = time.monotonic() + timeout
        while True:
            with device.answer_lock:
                for pid, result in device.answers:
                    if pid == packet.id:
                        return "Refused" if result else "Handed to radio"
            if self.lost.is_set() or self.stop.is_set() or time.monotonic() >= deadline:
                return ("Uncertain", packet.id)
            self.lost.wait(0.05)

    def run(self):
        from pubsub import pub

        pub.subscribe(self._incoming, "meshtastic.receive")
        pub.subscribe(self.disconnected, "meshtastic.connection.lost")
        next_send = 0
        while not self.stop.is_set():
            device = None
            try:
                self.lost.clear()
                device = (
                    connect(self.uri, mesh_port=self.mesh_port)
                    if self.mesh_port
                    else connect(self.uri)
                )
                ch = device.localNode.channels[self.channel]
                if (
                    not ch.role
                    or len(ch.settings.psk) not in (16, 32)
                    or not any(ch.settings.psk)
                ):
                    self.status = "Check private channel"
                    return
                if self.test_mesh and (
                    ch.settings.name != "Test Mesh"
                    or ch.settings.psk
                    != hashlib.sha256(b"Decentral IA test mesh").digest()
                ):
                    self.status = "Unexpected radio · blocked"
                    return
                if not self.store.bind(ch):
                    self.status = "Channel changed · blocked"
                    return
                self._activate(device)
                self.status = "Connected"
                while not self.stop.wait(0.5) and not self.lost.is_set():
                    self.settle()
                    if not device._queueHasFreeSpace():
                        self.status = "Radio busy"
                        continue
                    self.status = "Connected"
                    if time.monotonic() >= next_send:
                        started = time.monotonic()
                        # Shared checks and roles wait for messages. Parts of a Bitcoin
                        # transaction wait for everything else.
                        if (
                            self.store.dispatch(self.handoff, lambda: self.sent_ref)
                            or self.store.checks.dispatch(self.handoff)
                            or self.store.roles.dispatch(self.handoff)
                            or self.store.relay.dispatch(self.handoff)
                        ):
                            next_send = started + 10
            except (Exception, SystemExit) as exc:
                self.status = "Retrying · " + type(exc).__name__
            finally:
                if self.device is not None:
                    self.settle()
                    self.store.end_session()
                    self.store.checks.end_session()
                    self.store.roles.end_session()
                    self.store.relay.end_session()
                with self._lock:
                    self.device = None
                    self._early.clear()
                if device:
                    try:
                        device.close()
                    except Exception:
                        pass
            if self.status in ("Connected", "Radio busy"):
                self.status = "Reconnecting"
            self.stop.wait(5)

    def start(self):
        if self.uri:
            Thread(target=self.run, daemon=True).start()
