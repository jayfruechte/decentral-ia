import hashlib
import time
from collections import deque
from threading import Event, RLock, Thread

from google.protobuf.unknown_fields import UnknownFieldSet
from .signing import PORT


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
        self.answers = deque(maxlen=64)
        self.answer_lock = RLock()
        super().__init__(*args, **kwargs)

    def _handleQueueStatusFromRadio(self, status):
        super()._handleQueueStatusFromRadio(status)
        if status.mesh_packet_id:
            with self.answer_lock:
                self.answers.append((status.mesh_packet_id, status.res))


def connect(uri):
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

        return ObservedTCPInterface(address, timeout=20)
    if kind == "ble":
        from meshtastic.ble_interface import BLEInterface

        class ObservedBLEInterface(QueueObserver, BLEInterface):
            pass

        return ObservedBLEInterface(address, timeout=20)
    raise ValueError("Use usb:, tcp: or ble:")


class Radio:
    def __init__(self, store, uri, channel, test_mesh=False):
        self.test_mesh = test_mesh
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
        d = packet.get("decoded", {})
        if d.get("emoji"):
            return
        now = time.time()
        heard = timestamp(packet.get("rxTime"), now)
        if d.get("portnum") in ("PRIVATE_APP", PORT):
            self.store.companion(sender, d.get("payload"))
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

    def handoff(self, payload, timeout=8):
        device = self.device
        with device.answer_lock:
            device.answers.clear()
        packet = (
            device.sendData(payload, portNum=PORT, channelIndex=self.channel)
            if isinstance(payload, bytes)
            else device.sendText(payload, channelIndex=self.channel)
        )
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
                return "Uncertain"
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
                device = connect(self.uri)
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
                    if time.monotonic() >= next_send and device._queueHasFreeSpace():
                        started = time.monotonic()
                        if self.store.dispatch(self.handoff):
                            next_send = started + 10
            except (Exception, SystemExit) as exc:
                self.status = "Retrying · " + type(exc).__name__
            finally:
                with self._lock:
                    self.device = None
                    self._early.clear()
                if device:
                    try:
                        device.close()
                    except Exception:
                        pass
            if self.status == "Connected":
                self.status = "Reconnecting"
            self.stop.wait(5)

    def start(self):
        if self.uri:
            Thread(target=self.run, daemon=True).start()
