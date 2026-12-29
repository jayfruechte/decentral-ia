import CryptoKit
import Foundation

/// What a group's organizer says one member does. See docs/message-format/member-roles.md.
/// It's a label on signed messages. It never changes a review, a pin or a source count.
struct MemberRole: Equatable {
    struct Rights: OptionSet, Hashable {
        var rawValue: UInt8
        static let reports = Rights(rawValue: 1), followUps = Rights(rawValue: 2), checks = Rights(rawValue: 4)
        static let all: Rights = [.reports, .followUps, .checks]
        static let named: [(rights: Rights, title: String)] = [
            (.reports, "Sends reports"), (.followUps, "Adds follow-ups"), (.checks, "Checks reports"),
        ]
        var summary: String { Self.named.filter { contains($0.rights) }.map(\.title).joined(separator: ", ") }
    }

    static let length = 153
    private static let magic = Data("DRL1".utf8)

    /// Empty when the role was taken back. Roles this app doesn't know are left out.
    var rights: Rights
    /// The organizer's own clock, in whole seconds.
    var time: UInt32
    /// Which channel it's for.
    var channel: Data
    var member: Data
    var organizer: Data

    /// Names a channel by its key alone, so renaming it changes nothing.
    static func tag(channelKey: Data) -> Data {
        Data(SHA256.hash(data: Data("Decentral IA channel v1\0".utf8) + channelKey).prefix(16))
    }

    /// Nil unless it's well formed and its signature is good.
    init?(_ frame: Data) {
        let data = Data(frame) // start indexes at zero
        guard data.count == Self.length, data.prefix(4) == Self.magic else { return nil }
        rights = Rights(rawValue: data[4]).intersection(.all)
        time = data[5..<9].reduce(0) { $0 << 8 | UInt32($1) }
        channel = Data(data[9..<25])
        member = Data(data[25..<57])
        organizer = Data(data[57..<89])
        guard time != 0, member != organizer, let key = try? Curve25519.Signing.PublicKey(rawRepresentation: organizer),
              key.isValidSignature(data.suffix(64), for: data.prefix(89)) else { return nil }
    }

    static func frame(_ rights: Rights, for member: Data, channel: Data, time: UInt32, key: Curve25519.Signing.PrivateKey) throws -> Data {
        let body = magic + Data([rights.rawValue]) + withUnsafeBytes(of: time.bigEndian) { Data($0) } + channel + member
            + key.publicKey.rawRepresentation
        return body + (try key.signature(for: body))
    }
}

/// The roles that count on one channel: those from the organizer this phone's owner chose.
struct GroupRoles: Equatable {
    var organizer: Data
    /// Nil when it's the owner.
    var organizerName: String?
    /// Without members whose keys were revoked.
    var members: [Data: MemberRole.Rights] = [:]

    /// What to show beside something this key signed. Nil when there's nothing to say, which never means "not allowed".
    func label(for key: Data?, _ rights: MemberRole.Rights) -> String? {
        guard let key else { return nil }
        if key == organizer { return organizerName == nil ? nil : "The group's organizer" }
        guard members[key]?.contains(rights) == true else { return nil }
        let what = switch rights {
        case .reports: "send reports"
        case .followUps: "add follow-ups"
        default: "check reports"
        }
        return "\(organizerName ?? "You") chose them to \(what)"
    }

    /// How many of those who checked a report were chosen to, in words.
    func chosen(among checkers: [ReportChecks.Checker]) -> String? {
        let picked = checkers.filter { members[$0.key]?.contains(.checks) == true }
        guard !picked.isEmpty else { return nil }
        let unknown = picked.filter { $0.callsign == nil }.count
        var names = picked.compactMap(\.callsign)
        if unknown > 0 { names.append(unknown == 1 ? "1 key you don't know" : "\(unknown) keys you don't know") }
        return "\(organizerName ?? "You") chose \(names.formatted(.list(type: .and))) to check reports"
    }
}

/// One member's role as the organizer's own phone lists it.
struct GivenRole: Equatable {
    var rights: MemberRole.Rights
    /// Nil when it came from the owner's other device.
    var item: Outgoing?
}
