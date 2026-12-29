import Foundation

/// What the radio tells the phone. Field numbers follow Meshtastic's published mesh.proto and channel.proto.
enum FromRadio {
    case packet(MeshPacket)
    case myNode(UInt32)
    case node(NodeInfo)
    case channel(RadioChannel)
    case configComplete(UInt32)
    case rebooted
    /// The radio's answer to something we asked it to send.
    case queueStatus(QueueStatus)
    /// How many times the radio is set to let a message be passed on.
    case hopLimit(Int)
    case other

    init(_ data: Data) throws {
        self = .other
        var reader = ProtoReader(data)
        while let (field, value) = try reader.next() {
            switch field {
            case 2: if let d = value.data { self = .packet(try MeshPacket(d)) }
            case 3: if let d = value.data { self = .myNode(try Self.nodeNumber(d)) }
            case 4: if let d = value.data { self = .node(try NodeInfo(d)) }
            case 5: if let d = value.data, let limit = try Self.hopLimit(d) { self = .hopLimit(limit) }
            case 11: if let d = value.data { self = .queueStatus(try QueueStatus(d)) }
            case 7: if let id = value.uint32 { self = .configComplete(id) }
            case 8: if value.bool { self = .rebooted }
            case 10: if let d = value.data { self = .channel(try RadioChannel(d)) }
            default: break
            }
        }
    }

    /// Config → LoRa settings → hop limit. Nil for every other part of the config.
    private static func hopLimit(_ config: Data) throws -> Int? {
        var reader = ProtoReader(config)
        while let (field, value) = try reader.next() {
            guard field == 6, let lora = value.data else { continue }
            var inner = ProtoReader(lora)
            while let (field, value) = try inner.next() {
                if field == 8 { return value.uint32.map(Int.init) }
            }
        }
        return nil
    }

    private static func nodeNumber(_ data: Data) throws -> UInt32 {
        var reader = ProtoReader(data)
        while let (field, value) = try reader.next() {
            if field == 1 { return value.uint32 ?? 0 }
        }
        return 0
    }
}

struct QueueStatus: Equatable {
    /// 0 when the radio took the message.
    var result = 0
    var packet: UInt32 = 0
    /// Room left in the radio's sending queue, and its size. A zero is simply left out of the message.
    var free = 0
    var size = 0
    var isFull: Bool { size > 0 && free == 0 }

    init(_ data: Data) throws {
        var reader = ProtoReader(data)
        while let (field, value) = try reader.next() {
            switch field {
            case 1: result = Int(Int32(bitPattern: value.uint32 ?? 0))
            case 2: free = Int(value.uint32 ?? 0)
            case 3: size = Int(value.uint32 ?? 0)
            case 4: packet = value.uint32 ?? 0
            default: break
            }
        }
    }
}

struct MeshPacket {
    static let broadcast: UInt32 = 0xFFFF_FFFF

    enum Port { static let text = 1, position = 3, nodeInfo = 4, alert = 11 }

    var from: UInt32 = 0
    var to: UInt32 = 0
    var channel: Int = 0
    var id: UInt32 = 0
    /// When the radio heard it (seconds since 1970). 0 when the radio didn't know the time.
    var receivedAt: UInt32 = 0
    /// Firmware 2.8 and later: the radio checked the sender's signature and it was valid.
    var radioSigned = false
    var port = 0
    var payload = Data()
    /// How the last radio in the chain was heard: signal-to-noise and strength. Strength is 0 if it wasn't by radio.
    var snr: Float = 0
    var rssi: Int32 = 0
    var hopLimit: UInt32 = 0
    var hopStart: UInt32 = 0
    var viaInternet = false
    /// Not 0 for an emoji reaction to another message.
    var emoji: UInt32 = 0

    init() {}

    init(_ data: Data) throws {
        var reader = ProtoReader(data)
        while let (field, value) = try reader.next() {
            switch field {
            case 1: from = value.uint32 ?? 0
            case 2: to = value.uint32 ?? 0
            case 3: channel = Int(value.uint32 ?? 0)
            case 4: if let d = value.data { try readBody(d) }
            case 6: id = value.uint32 ?? 0
            case 7: receivedAt = value.uint32 ?? 0
            case 8: snr = Float(bitPattern: value.uint32 ?? 0)
            case 9: hopLimit = value.uint32 ?? 0
            case 12: rssi = Int32(bitPattern: value.uint32 ?? 0)
            case 14: viaInternet = value.bool
            case 15: hopStart = value.uint32 ?? 0
            case 22: radioSigned = value.bool
            default: break
            }
        }
    }

    private mutating func readBody(_ data: Data) throws {
        var reader = ProtoReader(data)
        while let (field, value) = try reader.next() {
            switch field {
            case 1: port = Int(value.uint32 ?? 0)
            case 2: payload = value.data ?? Data()
            case 8: emoji = value.uint32 ?? 0
            default: break
            }
        }
    }

    /// The readable text, if this is a text message (or a text alert).
    var text: String? {
        guard port == Port.text || port == Port.alert, emoji == 0 else { return nil }
        // Damaged characters show as “�”. Dropping the whole message could lose an SOS.
        return String(decoding: payload, as: UTF8.self)
    }
}

struct NodePosition: Equatable {
    var coordinate: Coordinate
    /// When the position was measured; 0 if the sender didn't say.
    var time: UInt32 = 0
    /// How many leading bits of the coordinate are real. 32 is exact, 0 means the sender didn't say.
    var precisionBits: Int = 0
    /// Typed in by the owner, not measured.
    var isSetByHand = false

    init(coordinate: Coordinate, time: UInt32, precisionBits: Int) {
        self.coordinate = coordinate
        self.time = time
        self.precisionBits = precisionBits
    }

    init?(_ data: Data) throws {
        var lat: UInt32?, lon: UInt32?, sent: UInt32 = 0, fix: UInt32 = 0
        var reader = ProtoReader(data)
        while let (field, value) = try reader.next() {
            switch field {
            case 1: lat = value.uint32
            case 2: lon = value.uint32
            case 4: sent = value.uint32 ?? 0
            case 5: isSetByHand = value.uint32 == 1
            case 7: fix = value.uint32 ?? 0
            case 23: precisionBits = Int(value.uint32 ?? 0)
            default: break
            }
        }
        guard let lat, let lon,
              let place = Coordinate(checking: Double(Int32(bitPattern: lat)) / 1e7,
                                     Double(Int32(bitPattern: lon)) / 1e7),
              place != Coordinate(latitude: 0, longitude: 0) else { return nil }
        coordinate = place
        time = fix != 0 ? fix : sent
    }

    /// Half the width of the square the sender could be in, in meters. Nil when unknown.
    var uncertainty: Double? {
        guard precisionBits > 0 else { return nil }
        guard precisionBits < 32 else { return 0 }
        return pow(2, Double(32 - precisionBits)) / 1e7 * 111_320 / 2
    }
}

struct NodeInfo {
    var number: UInt32 = 0
    var longName = ""
    var shortName = ""
    var position: NodePosition?
    /// Seconds since 1970; 0 if the radio doesn't know.
    var lastHeard: UInt32 = 0
    var viaInternet = false
    /// Its owner set it up to pass messages along: a router or repeater.
    var isRelay = false

    init() {}

    init(_ data: Data) throws {
        var reader = ProtoReader(data)
        while let (field, value) = try reader.next() {
            switch field {
            case 1: number = value.uint32 ?? 0
            case 2: if let d = value.data { try readUser(d) }
            case 3: if let d = value.data { position = try NodePosition(d) }
            case 5: lastHeard = value.uint32 ?? 0
            case 8: viaInternet = value.bool
            default: break
            }
        }
    }

    mutating func readUser(_ data: Data) throws {
        var reader = ProtoReader(data)
        while let (field, value) = try reader.next() {
            switch field {
            case 2: longName = value.string ?? ""
            case 3: shortName = value.string ?? ""
            case 7: isRelay = [2, 3, 4, 11].contains(value.uint32)
            default: break
            }
        }
    }
}

struct RadioChannel: Identifiable, Equatable, Codable {
    var index = 0
    var name = ""
    var isPrimary = false
    var isEnabled = false
    /// True when the channel has its own full-length key. The published default key is sent as one byte.
    var isPrivate = false
    /// Names a private channel's key without holding it. Nil in a list saved by an older version, until the radio connects.
    var tag: Data?

    var id: Int { index }
    var title: String { name.isEmpty ? (isPrimary ? "Primary (default)" : "Channel \(index)") : name }

    init(index: Int, name: String, isPrimary: Bool, isPrivate: Bool, tag: Data? = nil) {
        self.index = index
        self.name = name
        self.isPrimary = isPrimary
        self.isPrivate = isPrivate
        self.tag = tag
        isEnabled = true
    }

    init(_ data: Data) throws {
        var reader = ProtoReader(data)
        while let (field, value) = try reader.next() {
            switch field {
            case 1: index = Int(value.uint32 ?? 0)
            case 2:
                guard let settings = value.data else { break }
                var inner = ProtoReader(settings)
                while let (field, value) = try inner.next() {
                    if field == 2, let key = value.data {
                        isPrivate = key.count >= 16
                        tag = isPrivate ? MemberRole.tag(channelKey: key) : nil
                    }
                    if field == 3 { name = value.string ?? "" }
                }
            case 3:
                isPrimary = value.uint32 == 1
                isEnabled = value.uint32 != 0
            default: break
            }
        }
    }
}

/// Which of the radio's channels this phone takes messages from: a main one, which is also written to, and any others.
struct Listening: Equatable {
    var main: RadioChannel?
    /// By name, as every report keeps its channel. A name two channels share isn't used, since it can't say which is meant.
    var others: Set<String> = []

    func hears(_ channel: RadioChannel, among channels: [RadioChannel]) -> Bool {
        channel == main || (others.contains(channel.title) && channels.filter { $0.title == channel.title }.count == 1)
    }

    func channel(at index: Int, among channels: [RadioChannel]) -> RadioChannel? {
        if let main, main.index == index { return main }
        return channels.first { $0.index == index && hears($0, among: channels) }
    }

    /// Changes the main channel. Moving to one already being heard keeps the old one too, so nothing goes quiet.
    mutating func move(to channel: RadioChannel) {
        if others.remove(channel.title) != nil, let main, main.title != channel.title { others.insert(main.title) }
        main = channel
    }
}

enum ToRadio {
    static let defaultHopLimit = 3

    /// A text message to everyone on a channel. The radio fills in who it's from.
    /// Without a hop limit no other radio would pass it on, so one is always set.
    static func text(_ text: String, channel: Int, id: UInt32, hopLimit: Int) -> Data {
        message(Data(text.utf8), port: MeshPacket.Port.text, channel: channel, id: id, hopLimit: hopLimit)
    }

    static func message(_ payload: Data, port: Int, channel: Int, id: UInt32, hopLimit: Int) -> Data {
        var body = ProtoWriter()
        body.varint(1, UInt64(port))
        body.bytes(2, payload)
        var packet = ProtoWriter()
        packet.fixed32(2, MeshPacket.broadcast)
        if channel != 0 { packet.varint(3, UInt64(channel)) }
        packet.bytes(4, body.data)
        packet.fixed32(6, id)
        packet.varint(9, UInt64(hopLimit > 0 ? min(hopLimit, 7) : defaultHopLimit))
        var message = ProtoWriter()
        message.bytes(1, packet.data)
        return message.data
    }

    /// Asks the radio for its details, channels and known nodes, then any waiting messages.
    static func wantConfig(_ id: UInt32) -> Data {
        var writer = ProtoWriter()
        writer.varint(3, UInt64(id))
        return writer.data
    }

    /// Tells the radio this app is still here.
    static var heartbeat: Data {
        var writer = ProtoWriter()
        writer.bytes(7, Data())
        return writer.data
    }
}

/// Holds sending while the radio says its queue is full. It runs out, in case the radio never says otherwise.
struct BusyHold {
    static let wait: TimeInterval = 30
    private(set) var until: Date?

    mutating func note(_ status: QueueStatus, at now: Date = Date()) {
        until = status.isFull ? now.addingTimeInterval(Self.wait) : nil
    }

    mutating func clear() { until = nil }

    /// Seconds still to wait, or nil when sending may go ahead.
    func remaining(at now: Date = Date()) -> TimeInterval? {
        guard let until, until > now else { return nil }
        return until.timeIntervalSince(now)
    }
}
