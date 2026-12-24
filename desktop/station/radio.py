import time
from threading import Event, Thread


def connect(uri):
    kind, address = uri.split(":", 1)
    if kind == "usb":
        from meshtastic.serial_interface import SerialInterface

        return SerialInterface(devPath=address, timeout=20)
    if kind == "tcp":
        from meshtastic.tcp_interface import TCPInterface

        return TCPInterface(address, timeout=20)
    if kind == "ble":
        from meshtastic.ble_interface import BLEInterface

        return BLEInterface(address, timeout=20)
    raise ValueError("Use usb:, tcp: or ble:")


class Radio:
    def __init__(self, store, uri, channel):
        self.store, self.uri, self.channel = store, uri, channel
        self.status = "Connecting" if uri else "Local only"
        self.stop = Event()
        self.lost = Event()
        self.device = None

    def receive(self, packet, interface):
        if interface is not self.device or packet.get("channel", 0) != self.channel:
            return
        if (
            packet.get("to") != 0xFFFFFFFF
            or packet.get("from") == interface.localNode.nodeNum
        ):
            return
        text = packet.get("decoded", {}).get("text")
        if isinstance(text, str) and text.strip() and len(text.encode()) <= 233:
            # A temporary transport key only. Node numbers never authorize actions.
            ref = f"{packet.get('from')}/{packet['id']}" if packet.get("id") else None
            self.store.add(text, "Mesh", ref)

    def disconnected(self, interface):
        if self.device is interface:
            self.lost.set()

    def run(self):
        from pubsub import pub

        pub.subscribe(self.receive, "meshtastic.receive.text")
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
                if not self.store.bind(ch):
                    self.status = "Channel changed · blocked"
                    return
                self.device = device
                self.status = "Connected"
                while not self.stop.wait(0.5) and not self.lost.is_set():
                    if time.monotonic() >= next_send:
                        if self.store.dispatch(
                            lambda text: device.sendText(
                                text, channelIndex=self.channel
                            )
                        ):
                            next_send = time.monotonic() + 10
            except (Exception, SystemExit) as exc:
                self.status = "Retrying · " + type(exc).__name__
            finally:
                self.device = None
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
