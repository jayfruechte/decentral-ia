#!/usr/bin/env python3
"""A pretend mesh for testing without radios. Standard library only.

Every app that connects gets its own pretend Meshtastic radio, speaking the same network protocol a
real one does (TCP port 4403). What one app sends, the others hear. Type a line here to send it
as a third person using an ordinary radio.

    python3 tools/testmesh/testmesh.py

For drills on a network you trust: anyone on the same Wi-Fi can connect, and nothing is encrypted.
"""
import argparse, hashlib, ipaddress, random, shutil, signal, socket, struct, subprocess, sys, threading, time

BROADCAST = 0xFFFFFFFF
CHANNEL = "Test Mesh"
# Apps require a private channel. This key is public and protects nothing. It never changes, because the
# desktop app refuses a channel whose key does.
KEY = hashlib.sha256(b"Decentral IA test mesh").digest()
# Pretend radios that only share where they are: name, short name, latitude, longitude, how many bits of
# that are real (None: in the radio's list only, which never says), and role (2 passes messages along).
ANTENNAS = [("Test Rooftop", "ROOF", 41.6040, -93.6290, 32, 2), ("Test Neighbor A", "NBRA", 41.5750, -93.6350, 14, 0),
            ("Test Neighbor B", "NBRB", 41.5750, -93.6350, 14, 0), ("Test Attic", "ATTC", 41.5800, -93.5950, None, 0)]
KEPT = 32  # messages held for an app that went away, like a real radio's queue


def varint(n):
    out = bytearray()
    while n > 0x7F:
        out.append(n & 0x7F | 0x80)
        n >>= 7
    out.append(n)
    return bytes(out)


def num(field, n): return varint(field << 3) + varint(n)
def fixed(field, n): return varint(field << 3 | 5) + struct.pack("<I", n)
def blob(field, b): return varint(field << 3 | 2) + varint(len(b)) + b


def fields(data):
    """Field number → last value. Raises on damaged input."""
    found, i = {}, 0

    def read():
        nonlocal i
        n = shift = 0
        while True:
            b = data[i]
            i += 1
            n |= (b & 0x7F) << shift
            if b < 0x80:
                return n
            shift += 7

    while i < len(data):
        key = read()
        wire = key & 7
        if wire == 0:
            value = read()
        elif wire in (1, 5):
            size = 8 if wire == 1 else 4
            value = int.from_bytes(data[i:i + size], "little")
            i += size
        elif wire == 2:
            size = read()
            value = data[i:i + size]
            i += size
        else:
            raise ValueError("bad field")
        if i > len(data):
            raise ValueError("cut short")
        found[key >> 3] = value
    return found


def place(lat, lon, bits=None):
    """A Meshtastic position. Without `bits` it doesn't say how exact it is."""
    return (fixed(1, round(lat * 1e7) & 0xFFFFFFFF) + fixed(2, round(lon * 1e7) & 0xFFFFFFFF)
            + fixed(4, int(time.time())) + (num(23, bits) if bits else b""))


class Radio:
    """One pretend radio. It belongs to an address, so an app that reconnects gets the same one."""

    def __init__(self, ip, number):
        self.ip, self.number, self.name = ip, number, f"Test Radio {number & 0xFF}"
        self.app, self.waiting, self.ready = None, [], False


class Mesh:
    def __init__(self):
        self.lock, self.radios = threading.RLock(), []

    def attach(self, app, ip):
        with self.lock:
            radio = next((r for r in self.radios if r.ip == ip and r.app is None), None)
            if not radio:
                radio = Radio(ip, 0x7E570001 + len(self.radios))
                self.radios.append(radio)
            radio.app, radio.ready = app, False
            return radio

    def detach(self, radio, app):
        with self.lock:
            if radio.app is app:
                radio.app, radio.ready = None, False

    def configure(self, radio, nonce):
        """What a radio sends an app that has just connected, then anything it missed."""
        out = [blob(3, num(1, radio.number))]
        with self.lock:
            people = [radio] + [r for r in self.radios if r is not radio]
        for r in people:
            user = blob(1, b"!%08x" % r.number) + blob(2, r.name.encode()) + blob(3, b"T%d" % (r.number & 0xFF))
            out.append(blob(4, num(1, r.number) + blob(2, user) + fixed(5, int(time.time()))))
        for i, (name, short, lat, lon, _, role) in enumerate(ANTENNAS):
            number = 0x7E570081 + i
            user = blob(1, b"!%08x" % number) + blob(2, name.encode()) + blob(3, short.encode()) + num(7, role)
            out.append(blob(4, num(1, number) + blob(2, user) + blob(3, place(lat, lon)) + fixed(5, int(time.time()))))
        out.append(blob(10, num(1, 0) + blob(2, blob(2, b"\x01")) + num(3, 1)))
        out.append(blob(10, num(1, 1) + blob(2, blob(2, KEY) + blob(3, CHANNEL.encode())) + num(3, 2)))
        out += [blob(10, num(1, i) + blob(2, b"")) for i in range(2, 8)]
        out.append(num(7, nonce))
        # Sent by the radios themselves, so these say how exact they are.
        for i, (_, _, lat, lon, bits, _) in enumerate(ANTENNAS):
            if bits:
                out.append(blob(2, fixed(1, 0x7E570081 + i) + fixed(2, BROADCAST) + num(3, 0)
                                + blob(4, num(1, 3) + blob(2, place(lat, lon, bits)))
                                + fixed(6, random.getrandbits(32)) + fixed(7, int(time.time()))))
        with self.lock:
            for message in out + radio.waiting:
                write(radio.app, message)
            radio.waiting, radio.ready = [], True

    def send(self, sender, number, packet):
        """Delivers one packet to every other radio."""
        body = packet.get(4)
        if not body:
            return
        to, channel = packet.get(2, BROADCAST), packet.get(3, 0)
        heard = blob(2, fixed(1, number) + fixed(2, to) + num(3, channel) + blob(4, body)
                     + fixed(6, packet.get(6) or random.getrandbits(32)) + fixed(7, int(time.time())))
        inner = fields(body)
        who = sender.name if sender else "You"
        if inner.get(1) == 1:
            print(f"{time.strftime('%H:%M:%S')}  {who}: {inner.get(2, b'').decode('utf-8', 'replace')}", flush=True)
        with self.lock:
            for r in self.radios:
                if r is sender or to not in (BROADCAST, r.number):
                    continue
                try:
                    if r.app and r.ready:
                        write(r.app, heard)
                        continue
                except OSError:
                    pass
                r.waiting = (r.waiting + [heard])[-KEPT:]


def write(app, message):
    app.sendall(b"\x94\xc3" + struct.pack(">H", len(message)) + message)


def frames(app):
    data = b""
    while True:
        chunk = app.recv(4096)
        if not chunk:
            return
        data += chunk
        while True:
            start = data.find(b"\x94\xc3")
            if start < 0:
                data = data[-1:]
                break
            data = data[start:]
            if len(data) < 4:
                break
            size = struct.unpack(">H", data[2:4])[0]
            if size > 512:
                data = data[2:]
                continue
            if len(data) < 4 + size:
                break
            yield data[4:4 + size]
            data = data[4 + size:]


def serve(mesh, app, ip):
    app.settimeout(None)
    app.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
    app.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    radio = mesh.attach(app, ip)
    print(f"{time.strftime('%H:%M:%S')}  {ip} connected as {radio.name}", flush=True)
    try:
        for frame in frames(app):
            try:
                message = fields(frame)
                if 3 in message:
                    mesh.configure(radio, message[3])
                elif isinstance(message.get(1), bytes):
                    mesh.send(radio, radio.number, fields(message[1]))
            except (ValueError, IndexError):
                print(f"{time.strftime('%H:%M:%S')}  {radio.name} sent something unreadable", flush=True)
    except OSError:
        pass
    finally:
        mesh.detach(radio, app)
        app.close()
        print(f"{time.strftime('%H:%M:%S')}  {radio.name} disconnected", flush=True)


def own_address():
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        probe.connect(("192.0.2.1", 9))  # sends nothing; just asks which address would be used
        return probe.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        probe.close()


def main():
    options = argparse.ArgumentParser(description="A pretend mesh for testing without radios")
    options.add_argument("--port", type=int, default=4403)
    options.add_argument("--this-computer-only", action="store_true", help="don't accept apps on other devices")
    args = options.parse_args()

    door = socket.socket()
    door.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    door.bind(("127.0.0.1" if args.this_computer_only else "0.0.0.0", args.port))
    door.listen()
    mesh = Mesh()

    def accept():
        while True:
            app, (ip, _) = door.accept()
            if not ipaddress.ip_address(ip).is_private:
                app.close()
                continue
            threading.Thread(target=serve, args=(mesh, app, ip), daemon=True).start()

    threading.Thread(target=accept, daemon=True).start()
    signal.signal(signal.SIGTERM, signal.default_int_handler)  # tidy up however we're stopped
    advert = None
    if not args.this_computer_only and shutil.which("dns-sd"):
        advert = subprocess.Popen(["dns-sd", "-R", "Decentral IA Test Mesh", "_meshtastic._tcp", "local", str(args.port)],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    print(f"Test mesh running at {'127.0.0.1' if args.this_computer_only else own_address()}, port {args.port}. "
          f"Apps should use channel 1, \"{CHANNEL}\".\nType a message and press Return to send it. Control-C stops.", flush=True)
    try:
        for typed in sys.stdin:
            if typed.strip():
                mesh.send(None, 0x7E5700FF, {3: 1, 4: num(1, 1) + blob(2, typed.strip().encode()[:233])})
        threading.Event().wait()  # no keyboard attached: keep running
    except KeyboardInterrupt:
        pass
    finally:
        if advert:
            advert.terminate()


if __name__ == "__main__":
    main()
