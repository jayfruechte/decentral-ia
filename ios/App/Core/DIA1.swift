import CryptoKit
import Foundation

/// Signed reports and QR contacts, as described in docs/message-format/DIA1.md.
enum DIA1 {
    static let port = 256
    static let frameLength = 152
    /// The report ID suffix costs 38 bytes of the 165, leaving 127 for the report.
    static let suffixBytes = 38
    private static let magic = Data("DIA1".utf8)
    private static let contactDomain = Data("Decentral IA contact v1\0".utf8)
    private static let missing = Int32.min

    /// What a companion vouches for, once its signature has checked out.
    struct Proof: Equatable {
        var publicKey: Data
        /// Sixteen bytes, as hex. The same report keeps it however often it's sent.
        var reportID: String
        var observedAt: Date
        /// Hundred-thousandths of a degree; nil for NOLOC.
        var point: [Int32]?
        var digest: Data
    }

    struct Signed: Equatable {
        var text: String
        var companion: Data
    }

    enum Failure: Error { case notSignable, tooLong }

    struct Contact: Equatable {
        var publicKey: Data
        var callsign: String
    }

    // MARK: Text

    /// The text without its report ID, and the ID. Nil ID for ordinary text.
    static func split(_ text: String) -> (body: String, reportID: String?) {
        guard let match = text.firstMatch(of: /\ \[D1:([0-9a-f]{32})\]$/.anchorsMatchLineEndings(false)),
              match.range.upperBound == text.endIndex else { return (text, nil) }
        return (String(text[..<match.range.lowerBound]), String(match.1))
    }

    /// The coordinates a signed report states. Nil when the text isn't in the strict signed form.
    private static func point(of body: String) -> [Int32]?? {
        // Coordinates in a follow-up are only words.
        if FollowUp(body) != nil { return .some(nil) }
        guard let match = body.wholeMatch(of: /#([\p{L}\p{N}_-]+) (NOLOC|(-?\d{1,2}\.\d{2,5}),(-?\d{1,3}\.\d{2,5}))(?: \| .+)?/),
              match.1.lowercased() != "sos" else { return nil }
        guard let lat = match.3, let lon = match.4 else {
            // Readers take coordinates anywhere, so a NOLOC report mustn't hold any.
            if case .coordinate? = ReportParser().parse(body)?.location { return nil }
            return .some(nil)
        }
        guard let lat = Double(lat), let lon = Double(lon), abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return [Int32((lat * 100_000).rounded()), Int32((lon * 100_000).rounded())]
    }

    // MARK: Signing and checking

    static func reportID(publicKey: Data, nonce: Data) -> Data {
        Data(SHA256.hash(data: magic + publicKey + nonce).prefix(16))
    }

    /// Adds the report ID to `body` and makes the companion that signs the result.
    static func sign(_ body: String, key: Curve25519.Signing.PrivateKey, observedAt: Date = Date(),
                     nonce: Data = Data((0..<8).map { _ in UInt8.random(in: .min ... .max) })) throws -> Signed {
        guard split(body).reportID == nil, let point = point(of: body) else { throw Failure.notSignable }
        let publicKey = key.publicKey.rawRepresentation
        let id = reportID(publicKey: publicKey, nonce: nonce)
        let text = "\(body) [D1:\(hex(id))]"
        guard text.utf8.count <= Compose.maxBytes else { throw Failure.tooLong }
        var frame = magic + publicKey + nonce
        frame += bigEndian(UInt32(observedAt.timeIntervalSince1970))
        for value in point ?? [missing, missing] { frame += bigEndian(UInt32(bitPattern: value)) }
        frame += Data(SHA256.hash(data: Data(text.utf8)))
        let signature = try key.signature(for: frame + id)
        return Signed(text: text, companion: frame + signature)
    }

    /// Nil unless the companion is well formed and its signature is good.
    static func check(_ companion: Data) -> Proof? {
        let data = Data(companion) // start indexes at zero
        guard data.count == frameLength, data.prefix(4) == magic else { return nil }
        let publicKey = Data(data[4..<36]), nonce = Data(data[36..<44])
        let observed = word(data, 44)
        let lat = Int32(bitPattern: word(data, 48)), lon = Int32(bitPattern: word(data, 52))
        let id = reportID(publicKey: publicKey, nonce: nonce)
        guard observed != 0,
              (lat == missing && lon == missing) || (abs(Int64(lat)) <= 9_000_000 && abs(Int64(lon)) <= 18_000_000),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(data.suffix(64), for: Data(data.prefix(88)) + id) else { return nil }
        return Proof(publicKey: publicKey, reportID: hex(id), observedAt: Date(timeIntervalSince1970: Double(observed)),
                     point: lat == missing ? nil : [lat, lon], digest: Data(data[56..<88]))
    }

    /// True when the proof is for exactly this text.
    static func matches(_ text: String, _ proof: Proof) -> Bool {
        let parts = split(text)
        guard parts.reportID == proof.reportID, text.utf8.count <= Compose.maxBytes,
              Data(SHA256.hash(data: Data(text.utf8))) == proof.digest,
              let stated = point(of: parts.body) else { return false }
        return stated == proof.point
    }

    // MARK: Contacts

    static func isCallsign(_ name: String) -> Bool { name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_-]{0,23}/) != nil }

    static func card(_ key: Curve25519.Signing.PrivateKey, callsign: String) throws -> String {
        guard isCallsign(callsign) else { throw Failure.notSignable }
        let content = key.publicKey.rawRepresentation + Data(callsign.utf8)
        return "DIA1:" + base64URL(content + (try key.signature(for: contactDomain + content)))
    }

    /// Nil for anything malformed, written a second way, or with a bad signature.
    static func contact(from code: String) -> Contact? {
        guard code.wholeMatch(of: /DIA1:[A-Za-z0-9_-]{130,160}/) != nil else { return nil }
        let encoded = String(code.dropFirst(5))
        var standard = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while standard.count % 4 != 0 { standard += "=" }
        guard let data = Data(base64Encoded: standard), base64URL(data) == encoded, data.count > 96 else { return nil }
        let publicKey = Data(data.prefix(32)), content = Data(data.dropLast(64))
        guard let callsign = String(data: data.dropFirst(32).dropLast(64), encoding: .utf8), isCallsign(callsign),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(data.suffix(64), for: contactDomain + content) else { return nil }
        return Contact(publicKey: publicKey, callsign: callsign)
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    /// A key to compare by eye. Unbroken, it wraps with a hyphen that looks like part of the key.
    static func readable(_ key: Data) -> String {
        stride(from: 0, to: key.count, by: 2).map { hex(key.dropFirst($0).prefix(2)) }.joined(separator: " ")
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func bigEndian(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }

    private static func word(_ data: Data, _ offset: Int) -> UInt32 {
        data[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }
}
