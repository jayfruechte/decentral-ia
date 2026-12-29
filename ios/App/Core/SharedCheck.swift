import CryptoKit
import Foundation

/// "I checked this report myself", told to the group, or taken back. See docs/message-format/shared-checks.md.
/// It never changes a review, a pin or a source count.
struct SharedCheck: Equatable {
    /// Which report it's about.
    struct Subject: Hashable {
        /// The report's transmission. Both 0 when its text ends with a report ID, which survives being sent again.
        var from: UInt32
        var packet: UInt32
        var digest: Data
    }

    static let length = 145
    private static let magic = Data("DCK1".utf8)

    var subject: Subject
    /// False when it takes back an earlier one.
    var checked: Bool
    /// The signer's own clock, in whole seconds.
    var time: UInt32
    var publicKey: Data

    /// Nil unless it's well formed and its signature is good.
    init?(_ frame: Data) {
        let data = Data(frame) // start indexes at zero
        guard data.count == Self.length, data.prefix(4) == Self.magic, data[4] <= 1 else { return nil }
        func word(_ offset: Int) -> UInt32 { data[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        checked = data[4] == 1
        time = word(5)
        subject = Subject(from: word(9), packet: word(13), digest: Data(data[17..<49]))
        publicKey = Data(data[49..<81])
        guard time != 0, (subject.from == 0) == (subject.packet == 0),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(data.suffix(64), for: data.prefix(81)) else { return nil }
    }

    static func frame(_ subject: Subject, checked: Bool, time: UInt32, key: Curve25519.Signing.PrivateKey) throws -> Data {
        func bytes(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        let body = magic + Data([checked ? 1 : 0]) + bytes(time) + bytes(subject.from) + bytes(subject.packet)
            + subject.digest + key.publicKey.rawRepresentation
        return body + (try key.signature(for: body))
    }
}

extension Report {
    /// What a check of this report names. Nil for messages nobody may share a check of.
    var checkSubject: SharedCheck.Subject? {
        // Damaged characters are saved as "�", so this may not be what others received.
        guard category != .sos, weatherAlert == nil, !text.unicodeScalars.contains("\u{FFFD}") else { return nil }
        let digest = Data(SHA256.hash(data: Data(text.utf8)))
        if DIA1.split(text).reportID != nil { return .init(from: 0, packet: 0, digest: digest) }
        return from != 0 && packet != 0 ? .init(from: from, packet: packet, digest: digest) : nil
    }

    /// This phone's own report, or one its owner signed elsewhere.
    var isOwn: Bool { isMine || signer == .me }

    /// Whether the owner can tell the group they checked it.
    var canShareCheck: Bool { verdict == .verified && !isOwn && checkSubject != nil }
}

/// What others say about having checked a report, and what this phone's owner told them.
struct ReportChecks: Equatable {
    struct Checker: Equatable {
        var key: Data
        /// Nil when it isn't a contact.
        var callsign: String?
    }

    var others: [Checker] = []
    /// Contacts, by callsign.
    var contacts: [String] { others.compactMap(\.callsign) }
    /// Keys nobody here knows. One person can have any number.
    var unknown: Int { others.filter { $0.callsign == nil }.count }
    var mine: Mine?

    struct Mine: Equatable {
        var checked: Bool
        /// Nil when it came from the owner's other device.
        var item: Outgoing?
    }
}
