import Foundation

/// Just enough Protocol Buffers to talk to a radio: reads the fields we know and skips the rest,
/// so newer firmware that adds fields keeps working.
struct ProtoReader {
    enum Value {
        case varint(UInt64)
        case fixed64(UInt64)
        case bytes(Data)
        case fixed32(UInt32)
    }

    enum Failure: Error { case truncated, malformed }

    private let bytes: [UInt8]
    private var offset = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    /// The next field, or nil at the end of the message.
    mutating func next() throws -> (field: Int, value: Value)? {
        guard offset < bytes.count else { return nil }
        let key = try varint()
        let field = Int(truncatingIfNeeded: key >> 3)
        guard field > 0 else { throw Failure.malformed }
        switch key & 7 {
        case 0: return (field, .varint(try varint()))
        case 1: return (field, .fixed64(try fixed(8)))
        case 2:
            let length = try varint()
            guard length <= UInt64(bytes.count - offset) else { throw Failure.truncated }
            let end = offset + Int(length)
            defer { offset = end }
            return (field, .bytes(Data(bytes[offset..<end])))
        case 5: return (field, .fixed32(UInt32(truncatingIfNeeded: try fixed(4))))
        default: throw Failure.malformed
        }
    }

    private mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 70, by: 7) {
            guard offset < bytes.count else { throw Failure.truncated }
            let byte = bytes[offset]
            offset += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
        }
        throw Failure.malformed
    }

    private mutating func fixed(_ count: Int) throws -> UInt64 {
        guard bytes.count - offset >= count else { throw Failure.truncated }
        defer { offset += count }
        return (0..<count).reduce(0) { $0 | UInt64(bytes[offset + $1]) << UInt64(8 * $1) }
    }
}

extension ProtoReader.Value {
    var uint32: UInt32? {
        switch self {
        case .varint(let v): UInt32(truncatingIfNeeded: v)
        case .fixed32(let v): v
        default: nil
        }
    }
    var bool: Bool { if case .varint(let v) = self { v != 0 } else { false } }
    var data: Data? { if case .bytes(let d) = self { d } else { nil } }
    var string: String? { data.map { String(decoding: $0, as: UTF8.self) } }
}

struct ProtoWriter {
    private(set) var data = Data()

    mutating func varint(_ field: Int, _ value: UInt64) {
        key(field, 0)
        raw(value)
    }
    mutating func fixed32(_ field: Int, _ value: UInt32) {
        key(field, 5)
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    mutating func bytes(_ field: Int, _ value: Data) {
        key(field, 2)
        raw(UInt64(value.count))
        data.append(value)
    }
    mutating func string(_ field: Int, _ value: String) { bytes(field, Data(value.utf8)) }

    private mutating func key(_ field: Int, _ wire: UInt64) { raw(UInt64(field) << 3 | wire) }
    private mutating func raw(_ value: UInt64) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        data.append(UInt8(v))
    }
}
