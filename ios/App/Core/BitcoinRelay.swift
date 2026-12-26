import CryptoKit
import Foundation

/// Carries a Bitcoin transaction that a wallet has already signed. See docs/message-format/bitcoin-relay.md.
/// This app never holds a key, signs, changes or submits one. Someone with internet has to do that last part.
enum BitcoinNetwork: UInt8, CaseIterable, Identifiable {
    case main, testnet, signet, regtest

    var id: UInt8 { rawValue }
    var title: String {
        switch self {
        case .main: "Bitcoin"
        case .testnet: "Testnet"
        case .signet: "Signet"
        case .regtest: "Regtest"
        }
    }
}

/// A signed transaction, read only far enough to show what it is and refuse what plainly isn't one.
struct BitcoinTransaction: Equatable {
    static let maxBytes = RelayFrame.partBytes * RelayFrame.maxParts

    enum Problem: LocalizedError, Equatable {
        case notHex, partlySigned, notSigned, damaged, tooBig(Int)

        var errorDescription: String? {
            switch self {
            case .notHex: "That isn't a transaction. Copy the signed transaction from your wallet as hex."
            case .partlySigned: "This is an unfinished transaction (PSBT). Finish signing it in your wallet, then copy the final transaction."
            case .notSigned: "This transaction isn't signed. Sign it in your wallet first."
            case .damaged: "This transaction is incomplete or damaged."
            case .tooBig(let bytes): "Too big to send by radio: \(bytes) of \(BitcoinTransaction.maxBytes) bytes."
            }
        }
    }

    struct Output: Equatable {
        /// In satoshis.
        var amount: UInt64
        var script: Data

        var bitcoin: String { String(format: "%llu.%08llu BTC", amount / 100_000_000, amount % 100_000_000) }
    }

    var raw: Data
    /// As wallets and block explorers show it.
    var txid: String
    var outputs: [Output]

    init(hex: String) throws {
        let text = hex.filter { !$0.isWhitespace }
        if text.lowercased().hasPrefix("70736274ff") || text.hasPrefix("cHNidP") { throw Problem.partlySigned }
        guard !text.isEmpty, text.count % 2 == 0, text.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw Problem.notHex }
        guard text.count / 2 <= Self.maxBytes else { throw Problem.tooBig(text.count / 2) }
        let digits = Array(text.utf8)
        func value(_ digit: UInt8) -> UInt8 { digit < 58 ? digit - 48 : (digit | 32) - 87 }
        try self.init(Data(stride(from: 0, to: digits.count, by: 2).map { value(digits[$0]) << 4 | value(digits[$0 + 1]) }))
    }

    init(_ raw: Data) throws {
        guard raw.count <= Self.maxBytes else { throw Problem.tooBig(raw.count) }
        var reader = Reader(Data(raw))
        let version = try reader.take(4)
        let hasWitness = reader.data.count > 5 && reader.data[4] == 0 && reader.data[5] == 1
        if hasWitness { _ = try reader.take(2) }
        let start = reader.at
        let inputs = try reader.count()
        guard inputs > 0 else { throw Problem.damaged }
        var signed: [Bool] = []
        for _ in 0..<inputs {
            _ = try reader.take(36)
            signed.append(try !reader.take(try reader.count()).isEmpty)
            _ = try reader.take(4)
        }
        let count = try reader.count()
        guard count > 0 else { throw Problem.damaged }
        var outputs: [Output] = []
        for _ in 0..<count {
            let amount = try reader.take(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            guard amount <= 2_100_000_000_000_000 else { throw Problem.damaged }
            outputs.append(Output(amount: amount, script: try reader.take(try reader.count())))
        }
        let end = reader.at
        if hasWitness {
            for i in signed.indices {
                let items = try reader.count()
                for _ in 0..<items { _ = try reader.take(try reader.count()) }
                if items > 0 { signed[i] = true }
            }
        }
        let lockTime = try reader.take(4)
        guard reader.at == reader.data.count else { throw Problem.damaged }
        guard signed.allSatisfy({ $0 }) else { throw Problem.notSigned }
        self.raw = reader.data
        self.outputs = outputs
        let plain = version + reader.data[start..<end] + lockTime
        txid = DIA1.hex(Data(Self.hash(Self.hash(plain)).reversed()))
    }

    static func hash(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    private struct Reader {
        let data: Data
        var at = 0
        init(_ data: Data) { self.data = data }

        mutating func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= data.count - at else { throw Problem.damaged }
            defer { at += count }
            return Data(data[at..<at + count])
        }

        /// Bitcoin's variable-length number. Nothing here can be longer than the data itself.
        mutating func count() throws -> Int {
            let first = Int(try take(1)[0])
            guard first >= 253 else { return first }
            let value = try take(first == 253 ? 2 : first == 254 ? 4 : 8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            guard value <= UInt64(data.count) else { throw Problem.damaged }
            return Int(value)
        }
    }
}

extension BitcoinTransaction.Output {
    /// Where the money goes, written the way a wallet writes it. Nil for a script with no usual address.
    func address(on network: BitcoinNetwork) -> String? {
        let s = [UInt8](script), main = network == .main
        if s.count == 25, s[0...2] == [0x76, 0xa9, 20], s[23...] == [0x88, 0xac] { return Self.base58([main ? 0 : 111] + s[3..<23]) }
        if s.count == 23, s[0...1] == [0xa9, 20], s[22] == 0x87 { return Self.base58([main ? 5 : 196] + s[2..<22]) }
        let prefix = switch network { case .main: "bc"; case .testnet, .signet: "tb"; case .regtest: "bcrt" }
        if s.count == 22 || s.count == 34, s[0] == 0, Int(s[1]) == s.count - 2 { return Self.bech32(prefix, version: 0, Array(s[2...])) }
        if s.count == 34, s[0] == 0x51, s[1] == 32 { return Self.bech32(prefix, version: 1, Array(s[2...])) }
        return nil
    }

    private static func base58(_ payload: [UInt8]) -> String {
        let check = BitcoinTransaction.hash(BitcoinTransaction.hash(Data(payload))).prefix(4)
        let bytes = payload + check, letters = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")
        var digits: [Int] = []
        for byte in bytes {
            var carry = Int(byte)
            for i in digits.indices {
                carry += digits[i] << 8
                digits[i] = carry % 58
                carry /= 58
            }
            while carry > 0 {
                digits.append(carry % 58)
                carry /= 58
            }
        }
        return String(repeating: "1", count: bytes.prefix { $0 == 0 }.count) + String(digits.reversed().map { letters[$0] })
    }

    private static func bech32(_ prefix: String, version: UInt8, _ program: [UInt8]) -> String {
        var words = [version], held = 0, bits = 0
        for byte in program {
            held = held << 8 | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                words.append(UInt8(held >> bits & 31))
            }
            held &= (1 << bits) - 1
        }
        if bits > 0 { words.append(UInt8(held << (5 - bits) & 31)) }
        let expanded = prefix.utf8.map { $0 >> 5 } + [0] + prefix.utf8.map { $0 & 31 }
        var sum: UInt32 = 1
        for value in expanded + words + [0, 0, 0, 0, 0, 0] {
            let top = sum >> 25
            sum = (sum & 0x1ffffff) << 5 ^ UInt32(value)
            for (i, part) in [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3].enumerated() where top >> i & 1 == 1 { sum ^= UInt32(part) }
        }
        sum ^= version == 0 ? 1 : 0x2bc830a3
        let letters = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
        return prefix + "1" + String((words + (0..<6).map { UInt8(sum >> (5 * (5 - $0)) & 31) }).map { letters[Int($0)] })
    }
}

/// One radio message's worth of a transaction.
struct RelayFrame: Equatable {
    static let magic = Data("DBT1".utf8)
    static let partBytes = 152
    static let maxParts = 16
    private static let header = 15

    var network: BitcoinNetwork
    var part: Int
    var count: Int
    /// The first eight bytes of the whole transaction's SHA-256.
    var transfer: Data
    var data: Data

    init?(_ payload: Data) {
        let bytes = Data(payload) // start indexes at zero
        guard bytes.count > Self.header, bytes.count <= Self.header + Self.partBytes, bytes.prefix(4) == Self.magic,
              let network = BitcoinNetwork(rawValue: bytes[4]), (1...UInt8(Self.maxParts)).contains(bytes[6]), bytes[5] < bytes[6] else { return nil }
        self.network = network
        (part, count) = (Int(bytes[5]), Int(bytes[6]))
        transfer = Data(bytes[7..<15])
        data = Data(bytes[15...])
        guard part == count - 1 || data.count == Self.partBytes else { return nil }
    }

    private init(network: BitcoinNetwork, part: Int, count: Int, transfer: Data, data: Data) {
        (self.network, self.part, self.count, self.transfer, self.data) = (network, part, count, transfer, data)
    }

    var encoded: Data { Self.magic + Data([network.rawValue, UInt8(part), UInt8(count)]) + transfer + data }

    static func transfer(of raw: Data) -> Data { Data(BitcoinTransaction.hash(raw).prefix(8)) }

    static func split(_ transaction: BitcoinTransaction, network: BitcoinNetwork) -> [RelayFrame] {
        let raw = transaction.raw, id = transfer(of: raw)
        let starts = Array(stride(from: 0, to: raw.count, by: partBytes))
        return starts.enumerated().map { i, start in
            RelayFrame(network: network, part: i, count: starts.count, transfer: id, data: Data(raw[start..<min(start + partBytes, raw.count)]))
        }
    }

    /// The whole transaction, if every part is there and it checks out.
    static func join(_ parts: [Data], transfer: Data) -> BitcoinTransaction? {
        let raw = parts.reduce(Data(), +)
        guard Self.transfer(of: raw) == transfer else { return nil }
        return try? BitcoinTransaction(raw)
    }
}

/// A transaction someone sent over the radio, or that this phone sent.
struct Relay: Identifiable, Equatable {
    var id: Int64
    var network: BitcoinNetwork
    var channel: String
    var transaction: BitcoinTransaction
    var at: Date
    /// Nil when this phone is the sender.
    var from: UInt32?
    var senderName = ""

    var transfer: Data { RelayFrame.transfer(of: transaction.raw) }
}

/// One still coming in.
struct PartialRelay: Identifiable, Equatable {
    var id: String
    var senderName: String
    var count: Int
    var have: Set<Int>
    var lastHeard: Date

    /// Counting from one, as people do.
    var missing: [Int] { (0..<count).filter { !have.contains($0) }.map { $0 + 1 } }
}
