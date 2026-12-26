#if DEBUG
import Foundation

/// A pretend radio for the simulator, which has no Bluetooth. It sends encoded bytes, so everything
/// after the Bluetooth connection runs exactly as it does with a real radio.
final class DemoRadio: RadioLink {
    var onState: ((LinkState) -> Void)?
    var onFound: (([FoundRadio]) -> Void)?
    var onData: ((Data) -> Void)?

    private let name = "Demo radio"

    func start() {
        onState?(.loading(name))
        let now = UInt32(Date().timeIntervalSince1970)
        let messages = [
            Sample.myNode(1),
            Sample.node(0xA1, "Drake Neighbor"), Sample.node(0xA2, "Beaverdale Base"), Sample.node(0xA3, "Southside Sam"),
            Sample.channel(0, "", primary: true, key: Data([1])),
            Sample.channel(1, "DSM Reports", primary: false, key: Data(repeating: 7, count: 32)),
            Sample.configComplete(1),
            Sample.text("#FIRE 6th & University", from: 0xA1, id: 101, at: now - 240),
            Sample.text("#FIRE 6th & University", from: 0xA1, id: 101, at: now - 240), // the same transmission again
            Sample.text("#FIRE ON UNIVERSITY", from: 0xA2, id: 102, at: now - 200),
            Sample.text("Anyone else lose power tonight?", from: 0xA3, id: 103, at: now - 180),
            Sample.text("#ROAD 41.5868,-93.6250 bridge closed, use Grand", from: 0xA3, id: 104, at: now - 150),
            Sample.position(0xA2, 41.6200, -93.6700, at: now - 20),
            Sample.text("#POWER HERE lines down across the alley", from: 0xA2, id: 105, at: now - 10),
            Sample.text("#POWER HERE", from: 0xA3, id: 106, at: now - 5),
            Sample.text("Update ROAD @!000000a3-00000068 | One lane open now", from: 0xA2, id: 107, at: now - 4),
            Sample.text("Ended FIRE @!000000a1-00000065 | Fire's out, crews leaving", from: 0xA1, id: 108, at: now - 3),
        ]
        // -storm YES adds a made-up evening of reports, to try looking back.
        let storm = UserDefaults.standard.bool(forKey: "storm") ? Self.storm(before: now) : []
        for (i, message) in (messages + storm).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(i)) { [weak self] in self?.onData?(message) }
        }
    }

    private static func storm(before now: UInt32) -> [Data] {
        let reports: [(minutesAgo: UInt32, text: String)] = [
            (350, "#WEATHER 41.5720,-93.7900 | DRILL hail starting"), (335, "#WEATHER 41.5850,-93.7300 | DRILL hail, strong wind"),
            (322, "#ROAD 41.5790,-93.7120 | DRILL tree down, one lane"), (310, "#POWER 41.5905,-93.6990 | DRILL out for six blocks"),
            (296, "#WEATHER 41.6010,-93.6650 | DRILL wind damage to roofs"), (288, "#POWER 41.6055,-93.6600 | DRILL lines down"),
            (270, "#FIRE 41.6105,-93.6480 | DRILL garage"), (262, "#ROAD 41.6000,-93.6410 | DRILL blocked by a pole"),
            (240, "#FLOOD 41.5840,-93.6300 | DRILL water over the road"), (231, "#FLOOD 41.5800,-93.6180 | DRILL underpass closed"),
            (215, "#MEDICAL 41.5930,-93.6220 | DRILL first aid at the corner"), (198, "#SHELTER 41.5905,-93.6100 | DRILL open, 40 beds"),
            (180, "#ROAD 41.5960,-93.6000 | DRILL signals out"), (171, "#POWER 41.6120,-93.5900 | DRILL out east of here"),
            (150, "#FLOOD 41.5700,-93.5850 | DRILL creek rising"), (128, "#HAZARD 41.6200,-93.5700 | DRILL gas smell"),
            (105, "#SUPPLIES 41.5880,-93.6340 | DRILL water and batteries"), (84, "#WATER 41.6250,-93.6150 | DRILL main broken"),
            (62, "#ROAD 41.5790,-93.7100 | DRILL tree cleared"), (35, "#COMMS 41.6330,-93.6800 | DRILL relay back up"),
        ]
        return reports.enumerated().map { i, report in
            Sample.text(report.text, from: 0xB0 + UInt32(i % 6), id: 900 + UInt32(i), at: now - report.minutesAgo * 60)
        }
    }

    func scan() { onFound?([FoundRadio(id: UUID(), name: name, strength: -50)]) }
    func stopScan() {}
    func connect(_ id: UUID) { start() }
    func forget() { onState?(.idle) }
    func configured() { onState?(.connected(name)) }

    func send(_ message: Data, done: @escaping (SendResult) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { done(.sent) }
    }
}

/// Builds messages the way a radio encodes them. Used by the demo and the tests.
enum Sample {
    static func text(_ text: String, from: UInt32, id: UInt32, at time: UInt32, channel: UInt64 = 1,
                     to: UInt32 = MeshPacket.broadcast, signed: Bool = false, emoji: UInt32 = 0) -> Data {
        packet(port: 1, Data(text.utf8), from: from, id: id, at: time, channel: channel, to: to, signed: signed, emoji: emoji)
    }

    static func position(_ from: UInt32, _ lat: Double, _ lon: Double, at time: UInt32, bits: UInt64 = 32) -> Data {
        var p = ProtoWriter()
        p.fixed32(1, UInt32(bitPattern: Int32((lat * 1e7).rounded())))
        p.fixed32(2, UInt32(bitPattern: Int32((lon * 1e7).rounded())))
        p.fixed32(4, time)
        if bits > 0 { p.varint(23, bits) }
        return packet(port: 3, p.data, from: from, id: time ^ from, at: time)
    }

    static func packet(port: UInt64, _ payload: Data, from: UInt32, id: UInt32, at time: UInt32, channel: UInt64 = 1,
                       to: UInt32 = MeshPacket.broadcast, signed: Bool = false, emoji: UInt32 = 0) -> Data {
        var body = ProtoWriter()
        body.varint(1, port)
        body.bytes(2, payload)
        if emoji != 0 { body.fixed32(8, emoji) }
        var p = ProtoWriter()
        p.fixed32(1, from)
        p.fixed32(2, to)
        p.varint(3, channel)
        p.bytes(4, body.data)
        p.fixed32(6, id)
        if time != 0 { p.fixed32(7, time) }
        if signed { p.varint(22, 1) }
        return wrap(2, p.data)
    }

    static func myNode(_ number: UInt64) -> Data {
        var m = ProtoWriter()
        m.varint(1, number)
        return wrap(3, m.data)
    }

    static func node(_ number: UInt64, _ name: String) -> Data {
        var user = ProtoWriter()
        user.string(2, name)
        user.string(3, String(name.prefix(4)))
        var n = ProtoWriter()
        n.varint(1, number)
        n.bytes(2, user.data)
        return wrap(4, n.data)
    }

    static func channel(_ index: UInt64, _ name: String, primary: Bool, key: Data) -> Data {
        var settings = ProtoWriter()
        settings.bytes(2, key)
        settings.string(3, name)
        var c = ProtoWriter()
        c.varint(1, index)
        c.bytes(2, settings.data)
        c.varint(3, primary ? 1 : 2)
        return wrap(10, c.data)
    }

    static func configComplete(_ id: UInt64) -> Data {
        var w = ProtoWriter()
        w.varint(7, id)
        return w.data
    }

    private static func wrap(_ field: Int, _ data: Data) -> Data {
        var w = ProtoWriter()
        w.bytes(field, data)
        return w.data
    }
}
#endif
