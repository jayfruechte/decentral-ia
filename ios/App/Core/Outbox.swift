import CryptoKit
import Foundation

/// In the order they go out. A companion is the signature that follows a report or follow-up.
/// A check tells the group you checked a report. A role tells it what a member does. A relay is part of someone's Bitcoin transaction, which waits for everything else.
enum OutgoingKind: String, CaseIterable { case report, companion, chat, followUp, check, role, relay }

/// What we know about a message on its way out. None of these says anyone received it.
enum OutgoingState: String {
    /// Queued on this phone.
    case waiting
    /// Being handed to the radio.
    case sending
    /// The radio took it.
    case sent
    /// The connection dropped mid-handover, so the radio may or may not have it.
    case uncertain
    /// The radio refused it.
    case failed
    /// Uncertain, and the person has taken it off the list.
    case dismissed
}

struct Outgoing: Identifiable, Equatable {
    var id: Int64
    var kind: OutgoingKind
    /// The channel it was written for, by name. It never goes out on a different one.
    var channel: String
    /// The person agreed to post this on a public channel.
    var publicOK: Bool
    /// Chosen once. A retry reuses it, so receivers count the message once.
    var packet: UInt32
    var text: String
    var state: OutgoingState
    var createdAt: Date
    /// When the person last asked for it to be sent.
    var approvedAt: Date
    var from: UInt32?
    /// The report a companion belongs to.
    var parent: Int64?
    /// A companion's bytes. Text messages have none.
    var data: Data?

    /// The key that made a companion, a shared check or a role.
    var signingKey: Data? { data.flatMap { DIA1.check($0)?.publicKey ?? SharedCheck($0)?.publicKey ?? MemberRole($0)?.organizer } }

    /// Too old to send without asking again.
    func isStale(at now: Date) -> Bool { state != .sent && state != .sending && state != .dismissed && now.timeIntervalSince(approvedAt) > Outbox.staleAfter }
}

/// The rules for sending: what goes next, how often, and what must wait for the person. No radio in here.
final class Outbox {
    static let staleAfter: TimeInterval = 15 * 60
    static let minimumGap: TimeInterval = 10
    static let perMinute = 6

    struct NeedsPublicConfirmation: Error {}

    private let store: Store

    init(store: Store) {
        self.store = store
    }

    /// Queues text that `Compose` has already checked.
    @discardableResult
    func add(_ kind: OutgoingKind, _ text: String, channel: RadioChannel, publicConfirmed: Bool = false,
             packet: UInt32 = .random(in: 1...UInt32.max), now: Date = Date()) throws -> Int64 {
        guard channel.isPrivate || publicConfirmed else { throw NeedsPublicConfirmation() }
        return try store.addOutgoing(kind: kind, channel: channel.title, publicOK: !channel.isPrivate, packet: packet,
                                     text: text, at: now)
    }

    /// Queues a signed report and the companion that follows it, together or not at all.
    @discardableResult
    func add(_ signed: DIA1.Signed, as kind: OutgoingKind = .report, channel: RadioChannel, publicConfirmed: Bool = false,
             packet: UInt32 = .random(in: 1...UInt32.max), companionPacket: UInt32 = .random(in: 1...UInt32.max),
             now: Date = Date()) throws -> Int64 {
        guard channel.isPrivate || publicConfirmed else { throw NeedsPublicConfirmation() }
        var id: Int64 = 0
        try store.transaction {
            id = try store.addOutgoing(kind: kind, channel: channel.title, publicOK: !channel.isPrivate, packet: packet,
                                       text: signed.text, at: now)
            _ = try store.addOutgoing(kind: .companion, channel: channel.title, publicOK: !channel.isPrivate,
                                      packet: companionPacket, text: "", at: now, parent: id, data: signed.companion)
        }
        return id
    }

    struct NeedsPrivateChannel: Error {}

    /// Queues a transaction, or just some of its parts again. Parts already waiting or sent are replaced.
    func add(_ relay: BitcoinTransaction, network: BitcoinNetwork, parts: Set<Int>? = nil, channel: RadioChannel,
             now: Date = Date()) throws {
        guard channel.isPrivate else { throw NeedsPrivateChannel() }
        let frames = RelayFrame.split(relay, network: network).filter { parts?.contains($0.part) ?? true }
        try store.transaction {
            try store.addSentRelay(relay, network: network, channel: channel.title, at: now)
            let queue = try store.outgoing().filter { $0.kind == .relay && $0.channel == channel.title }
            for frame in frames {
                let data = frame.encoded, same = queue.filter { $0.data == data }
                // One being handed over right now will finish by itself.
                guard !same.contains(where: { $0.state == .sending }) else { continue }
                for old in same { try store.drop(old) }
                try store.addOutgoing(kind: .relay, channel: channel.title, publicOK: false, packet: .random(in: 1...UInt32.max),
                                      text: "", at: now, data: data)
            }
        }
    }

    struct CannotShare: Error {}

    /// Tells the group the owner checked a report, or takes that back.
    func share(_ report: Report, checked: Bool, key: Curve25519.Signing.PrivateKey, channel: RadioChannel, now: Date = Date()) throws {
        guard channel.isPrivate else { throw NeedsPrivateChannel() }
        let publicKey = key.publicKey.rawRepresentation
        guard let subject = report.checkSubject, !report.isOwn, !checked || report.verdict == .verified,
              try !store.isRevoked(publicKey) else { throw CannotShare() }
        try store.transaction {
            let last = try store.check(subject, by: publicKey, channel: channel.title)
            guard checked || last != nil else { throw CannotShare() }
            let earlier = try store.outgoing().filter { item in
                item.kind == .check && item.channel == channel.title
                    && item.data.flatMap(SharedCheck.init).map { $0.subject == subject && $0.publicKey == publicKey } == true
            }
            let unsent = earlier.filter { $0.state == .waiting || $0.state == .failed }
            for item in unsent { try store.drop(item) }
            // Nobody was told, so there's nothing to take back. Without any record, another device may have told them.
            if !checked, !earlier.isEmpty, earlier.count == unsent.count {
                return try store.forgetCheck(subject, by: publicKey, channel: channel.title)
            }
            // A clock set back mustn't make this look older than the one it replaces.
            let time = max(UInt32(clamping: Int(now.timeIntervalSince1970)), last.map { $0.time &+ 1 } ?? 1)
            let frame = try SharedCheck.frame(subject, checked: checked, time: time, key: key)
            guard let check = SharedCheck(frame) else { throw CannotShare() }
            try store.save(check, frame: frame, channel: channel.title, at: now)
            try store.addOutgoing(kind: .check, channel: channel.title, publicOK: false, packet: .random(in: 1...UInt32.max),
                                  text: "", at: now, data: frame)
        }
    }

    /// Tells the group what a member does, or with no rights takes that back. Asking again sends it again.
    func give(_ rights: MemberRole.Rights, to member: Data, key: Curve25519.Signing.PrivateKey, channel: RadioChannel, now: Date = Date()) throws {
        guard channel.isPrivate, let tag = channel.tag else { throw NeedsPrivateChannel() }
        let mine = key.publicKey.rawRepresentation
        guard try store.organizer(of: tag) == mine, member != mine, try !store.isRevoked(mine), try store.isContact(member) else { throw CannotShare() }
        try store.transaction {
            let last = try store.role(of: member, by: mine, channel: tag)
            guard !rights.isEmpty || last != nil else { throw CannotShare() }
            let earlier = try store.outgoing().filter { item in
                item.kind == .role && item.data.flatMap(MemberRole.init).map { $0.member == member && $0.organizer == mine && $0.channel == tag } == true
            }
            let unsent = earlier.filter { $0.state == .waiting || $0.state == .failed }
            for item in unsent { try store.drop(item) }
            // Nobody was told, so there's nothing to take back. Without any record, another device may have told them.
            if rights.isEmpty, !earlier.isEmpty, earlier.count == unsent.count {
                return try store.forgetRole(of: member, by: mine, channel: tag)
            }
            let time = max(UInt32(clamping: Int(now.timeIntervalSince1970)), last.map { $0.time &+ 1 } ?? 1)
            let frame = try MemberRole.frame(rights, for: member, channel: tag, time: time, key: key)
            guard let role = MemberRole(frame) else { throw CannotShare() }
            try store.save(role, frame: frame, at: now)
            try store.addOutgoing(kind: .role, channel: channel.title, publicOK: false, packet: .random(in: 1...UInt32.max),
                                  text: "", at: now, data: frame)
        }
    }

    /// Anything that was mid-handover when the app stopped may or may not have gone.
    func recover() throws {
        for var item in try store.outgoing() where item.state == .sending {
            item.state = .uncertain
            try store.update(item)
        }
    }

    /// Why a waiting item isn't going out, when the reason needs the person or the radio.
    static func hold(_ item: Outgoing, channels: [RadioChannel], now: Date) -> String? {
        if item.isStale(at: now) { return "More than 15 minutes old" }
        guard let channel = channels.first(where: { $0.title == item.channel }) else {
            return "The radio has no channel named \(item.channel)"
        }
        if !channel.isPrivate && !item.publicOK { return "\(item.channel) is now public" }
        if item.kind == .role, item.data.flatMap(MemberRole.init)?.channel != channel.tag { return "\(item.channel) has a new key" }
        return nil
    }

    /// Why nothing can go just yet, if the pause between messages is the reason. Changes nothing.
    func pace(now: Date) throws -> String? {
        let past = try store.attempts().filter { $0 <= now }
        if past.filter({ now.timeIntervalSince($0) < 60 }).count >= Self.perMinute { return "Six a minute at most: waiting" }
        if let last = past.last, now.timeIntervalSince(last) < Self.minimumGap { return "Waiting its turn: one message every 10 seconds" }
        return nil
    }

    /// The earliest another attempt is allowed.
    func allowedAt(now: Date) throws -> Date {
        // A clock set backwards mustn't block sending for hours.
        try store.clampAttempts(to: now)
        let attempts = try store.attempts()
        var allowed = now
        if let last = attempts.last { allowed = max(allowed, last.addingTimeInterval(Self.minimumGap)) }
        let recent = attempts.filter { now.timeIntervalSince($0) < 60 }
        if recent.count >= Self.perMinute {
            allowed = max(allowed, recent[recent.count - Self.perMinute].addingTimeInterval(60))
        }
        return allowed
    }

    /// The item that would go next, reports before chat, and the channel to use. Ignores the rate limit.
    func next(channels: [RadioChannel], now: Date) throws -> (item: Outgoing, channel: RadioChannel)? {
        let all = try store.outgoing()
        let ready = try all.filter { item in
            guard item.state == .waiting, Self.hold(item, channels: channels, now: now) == nil else { return false }
            // One being handed over when its key was replaced can come back here to be sent again.
            if let key = item.signingKey, try store.isRevoked(key) { return false }
            // A signature never goes ahead of its report.
            guard let parent = item.parent else { return true }
            return all.contains { $0.id == parent && $0.state == .sent }
        }
        guard let item = OutgoingKind.allCases.lazy.compactMap({ kind in ready.first { $0.kind == kind } }).first,
              let channel = channels.first(where: { $0.title == item.channel }) else { return nil }
        return (item, channel)
    }

    /// Records the attempt before anything reaches the radio, so a crash can't lose track of it.
    func begin(_ item: Outgoing, from node: UInt32, now: Date) throws {
        var item = item
        item.state = .sending
        item.from = item.from ?? node // a retry stays the same transmission in our own records
        try store.transaction {
            try store.update(item)
            try store.noteAttempt(at: now)
        }
    }

    /// Records how a handover ended. Ignored unless that message is still being handed over.
    @discardableResult
    func finish(packet: UInt32, _ state: OutgoingState) throws -> Outgoing? {
        guard var item = try store.outgoing().first(where: { $0.packet == packet && $0.state == .sending }) else { return nil }
        item.state = state
        try store.update(item)
        try startCompanionClock(after: item)
        return item
    }

    /// A signature's 15 minutes run from when its report reached the radio.
    private func startCompanionClock(after report: Outgoing, now: Date = Date()) throws {
        guard report.kind == .report || report.kind == .followUp, report.state == .sent else { return }
        for var item in try store.outgoing() where item.parent == report.id && item.state == .waiting {
            item.approvedAt = max(item.approvedAt, now)
            try store.update(item)
        }
    }

    /// The radio's own answer. It can arrive before or after the handover finishes.
    @discardableResult
    func answered(_ status: QueueStatus) throws -> Outgoing? {
        guard var item = try store.outgoing().first(where: { $0.packet == status.packet && $0.state != .waiting }) else { return nil }
        item.state = status.result == 0 ? .sent : .failed
        try store.update(item)
        try startCompanionClock(after: item)
        return item
    }

    /// Stops showing a message that may or may not have gone. The record stays, so its report stays ours.
    func dismiss(_ id: Int64) throws {
        guard var item = try store.outgoing().first(where: { $0.id == id }), item.state == .uncertain else { return }
        item.state = .dismissed
        try store.update(item)
        try store.removeCompanions(of: id)
    }

    /// The person asks to send it (again). This also approves an old one.
    func retry(_ id: Int64, channels: [RadioChannel], publicConfirmed: Bool = false, now: Date = Date()) throws {
        guard var item = try store.outgoing().first(where: { $0.id == id }), item.state != .sending else { return }
        if let channel = channels.first(where: { $0.title == item.channel }), !channel.isPrivate {
            guard item.publicOK || publicConfirmed else { throw NeedsPublicConfirmation() }
            item.publicOK = true
        }
        item.state = .waiting
        item.approvedAt = now
        try store.update(item)
        for var companion in try store.outgoing() where companion.parent == id && companion.state != .sending {
            if companion.state != .sent { companion.state = .waiting }
            companion.approvedAt = now
            companion.publicOK = item.publicOK
            try store.update(companion)
        }
    }
}
