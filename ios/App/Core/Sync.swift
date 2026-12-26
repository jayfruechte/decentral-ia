import CryptoKit
import Foundation

/// Copies the owner's reviews and private map between this phone and their own desktop station.
/// The rules are in docs/message-format/sync.md. The phone does all the comparing.
enum Sync {
    /// The owner's review of one report, in the shared form. An untouched report has an empty one.
    struct Review: Codable, Hashable {
        var verdict: String?
        var note = ""
        var moved: [Int]?
        /// 0 means it never expires.
        var keep: Int?

        /// Only this part, with the rest left empty.
        func only(_ part: Part) -> Review {
            switch part {
            case .decision: Review(verdict: verdict, note: note)
            case .pin: Review(moved: moved)
            case .time: Review(keep: keep)
            }
        }

        mutating func take(_ part: Part, from other: Review) {
            switch part {
            case .decision: (verdict, note) = (other.verdict, other.note)
            case .pin: moved = other.moved
            case .time: keep = other.keep
            }
        }
    }

    enum Part: CaseIterable, Hashable { case decision, pin, time }
    enum Side { case phone, desktop }

    /// A note, line or area.
    struct Mark: Codable, Equatable {
        var uid: String
        var kind: String
        var title: String
        var points: [[Int]]

        func sameContent(as other: Mark) -> Bool { kind == other.kind && title == other.title && points == other.points }

        var isUsable: Bool {
            Sync.isUID(uid) && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && points.allSatisfy(Sync.isPoint)
                && (kind == "note" ? points.count == 1 : kind == "line" && points.count >= 2)
        }
    }

    /// What the desktop has.
    struct DesktopState: Decodable {
        struct Report: Decodable {
            var id: Int64
            var keys: [String]
            var text: String
            var verdict: String?
            var note: String
            var moved: [Int]?
            var keep: Int?

            var review: Review { Review(verdict: verdict, note: note, moved: moved, keep: keep) }
            var isUsable: Bool {
                (verdict == nil || Verdict(rawValue: verdict!) != nil) && (moved == nil || Sync.isPoint(moved!)) && (keep ?? 0) >= 0
            }
        }

        var store: String
        var counter: Int
        var hash: String
        var reports: [Report]
        var marks: [Mark]
    }

    /// What this phone has.
    struct PhoneState {
        struct Item {
            var report: Report
            var text: String
            var review: Review
            var keys: [String] { ([report.key] + report.repeats).map { "\($0.from)/\($0.packet)" } }
        }

        var items: [Item]
        var marks: [Mark]
    }

    /// How both sides stood after the last sync. Something missing now was deleted only if it's in here.
    struct Base: Codable, Equatable {
        var store = ""
        var counter = 0
        /// By text hash and transmission, once for each transmission.
        var reviews: [String: Review] = [:]
        var marks: [String: Mark] = [:]
    }

    /// A review changed differently on each side. The owner chooses.
    struct Conflict: Hashable, Identifiable {
        var report: Int64
        var part: Part
        var phone: Review
        var desktop: Review
        var id: Self { self }
    }

    /// Changes for the desktop.
    struct Changes: Encodable {
        struct NewReview: Encodable {
            var id: Int64
            var text: String
            var review: Review

            private enum Key: CodingKey { case id, text, verdict, note, moved, keep }
            func encode(to encoder: Encoder) throws {
                var out = encoder.container(keyedBy: Key.self)
                try out.encode(id, forKey: .id)
                try out.encode(text, forKey: .text)
                try out.encode(review.verdict, forKey: .verdict) // nil is written as null
                try out.encode(review.note, forKey: .note)
                try out.encode(review.moved, forKey: .moved)
                try out.encode(review.keep, forKey: .keep)
            }
        }

        var type = "apply"
        var hash: String
        var reviews: [NewReview] = []
        var put: [Mark] = []
        var delete: [String] = []
    }

    struct Applied {
        var counter: Int
        var reviews: Set<Int64> = []
        var marks: Set<String> = []
    }

    static func micro(_ degrees: Double) -> Int { Int((degrees * 1_000_000 + 0.5).rounded(.down)) }
    static func micro(_ place: Coordinate) -> [Int] { [micro(place.latitude), micro(place.longitude)] }
    static func place(_ point: [Int]) -> Coordinate { Coordinate(latitude: Double(point[0]) / 1e6, longitude: Double(point[1]) / 1e6) }
    static func isPoint(_ p: [Int]) -> Bool {
        p.count == 2 && (-90_000_000...90_000_000).contains(p[0]) && (-180_000_000...180_000_000).contains(p[1])
    }
    static func isUID(_ s: String) -> Bool { s.utf8.count == 32 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    static func newUID() -> String { (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
    static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
}

extension Report {
    /// The owner's review as sync describes it.
    var syncReview: Sync.Review {
        let keep = keepUntil.map { $0 == .distantFuture ? 0 : Int($0.timeIntervalSince1970) }
        return Sync.Review(verdict: verdict?.rawValue, note: verdict == .accepted || verdict == .verified ? note : "",
                           moved: movedTo.map(Sync.micro), keep: keep)
    }
}

// MARK: Combining

extension Sync {
    /// Everything one sync will do. Nothing has happened yet.
    struct Plan {
        struct Pair {
            var item: PhoneState.Item
            var desktopID: Int64
            var keys: [String]
            var desktop: Review
            var base: Review
            var phoneAfter: Review
            var desktopAfter: Review
        }

        var changes: Changes
        var pairs: [Pair] = []
        /// Phone marks that take another ID, old to new.
        var renamed: [String: String] = [:]
        var phoneBefore: [String: Mark] = [:]
        var phoneAfter: [String: Mark] = [:]
        var desktopAfter: [String: Mark] = [:]
        fileprivate var desktopBefore: [String: Mark] = [:]
        fileprivate var base = Base()
        /// Marks from the desktop this phone can't show. They're left alone.
        var unusable: Set<String> = []
        var conflicts: [Conflict] = []
        /// Reviews here of reports the desktop doesn't have, and the other way around.
        var waitingHere = 0
        var waitingThere = 0

        /// The base to keep once the desktop has answered. Only what both sides now agree on moves forward.
        func newBase(store: String, after applied: Applied) -> Base {
            var new = Base(store: store, counter: applied.counter)
            for pair in pairs {
                let desktop = applied.reviews.contains(pair.desktopID) ? pair.desktop : pair.desktopAfter
                var agreed = pair.base
                for part in Part.allCases where pair.phoneAfter.only(part) == desktop.only(part) { agreed.take(part, from: desktop) }
                if agreed != Review() { for key in pair.keys { new.reviews[key] = agreed } }
            }
            var desktop = desktopAfter
            for uid in applied.marks { desktop[uid] = desktopBefore[uid] }
            for uid in Set(phoneAfter.keys).union(desktop.keys).union(base.marks.keys) {
                let agreed = !unusable.contains(uid) && phoneAfter[uid] == desktop[uid]
                new.marks[uid] = agreed ? desktop[uid] : base.marks[uid]
            }
            return new
        }

        var phoneChanges: Int {
            pairs.filter { $0.phoneAfter != $0.item.review }.count
                + Set(phoneAfter.keys).union(renamedBefore.keys).filter { phoneAfter[$0] != renamedBefore[$0] }.count
        }
        /// This phone's marks under the IDs they'll have.
        var renamedBefore: [String: Mark] {
            Dictionary(uniqueKeysWithValues: phoneBefore.map { uid, mark in
                var mark = mark
                mark.uid = renamed[uid] ?? uid
                return (mark.uid, mark)
            })
        }
    }

    /// Compares both sides with how they stood after the last sync.
    static func merge(phone: PhoneState, desktop: DesktopState, base saved: Base?, choices: [Conflict: Side] = [:],
                      newID: () -> String = newUID) throws -> Plan {
        // Another database, or one that synced or was restored since, counts as a first sync: nothing is deleted.
        let base = saved.flatMap { $0.store == desktop.store && $0.counter == desktop.counter ? $0 : nil }
        guard Set(desktop.marks.map(\.uid)).count == desktop.marks.count,
              Set(desktop.reports.map(\.id)).count == desktop.reports.count else { throw SyncFailure.unreadable }
        var plan = Plan(changes: Changes(hash: desktop.hash))
        plan.base = base ?? Base()
        combineReviews(phone, desktop, choices, &plan)
        combineMarks(phone, desktop, isFirst: base == nil, newID, &plan)
        return plan
    }

    private static func combineReviews(_ phone: PhoneState, _ desktop: DesktopState, _ choices: [Conflict: Side], _ plan: inout Plan) {
        // A report matches when its exact text and one of its transmissions do.
        var here: [String: Int] = [:]
        for (i, item) in phone.items.enumerated() {
            for key in item.keys where here["\(item.text) \(key)"] == nil { here["\(item.text) \(key)"] = i }
        }
        var paired: Set<Int> = []
        for other in desktop.reports {
            let theirKeys = other.keys.map { "\(other.text) \($0)" }
            guard other.isUsable, let i = theirKeys.compactMap({ here[$0] }).first(where: { !paired.contains($0) }) else {
                if other.review != Review() { plan.waitingThere += 1 }
                continue
            }
            paired.insert(i)
            let item = phone.items[i]
            let keys = Set(theirKeys + item.keys.map { "\(item.text) \($0)" }).sorted()
            // Two different memories of one report are no memory.
            let known = Set(keys.compactMap { plan.base.reviews[$0] })
            let before = known.count == 1 ? known.first! : Review()
            var pair = Plan.Pair(item: item, desktopID: other.id, keys: keys, desktop: other.review, base: before,
                                 phoneAfter: item.review, desktopAfter: other.review)
            for part in Part.allCases {
                let mine = item.review.only(part), theirs = other.review.only(part)
                if mine == theirs { continue }
                if theirs == before.only(part) {
                    pair.desktopAfter.take(part, from: mine)
                } else if mine == before.only(part) {
                    pair.phoneAfter.take(part, from: theirs)
                } else {
                    let conflict = Conflict(report: item.report.id, part: part, phone: mine, desktop: theirs)
                    switch choices[conflict] {
                    case .phone: pair.desktopAfter.take(part, from: mine)
                    case .desktop: pair.phoneAfter.take(part, from: theirs)
                    case nil: plan.conflicts.append(conflict)
                    }
                }
            }
            if pair.desktopAfter != pair.desktop {
                plan.changes.reviews.append(.init(id: other.id, text: other.text, review: pair.desktopAfter))
            }
            plan.pairs.append(pair)
        }
        plan.waitingHere = phone.items.indices.filter { !paired.contains($0) && phone.items[$0].review != Review() }.count
    }

    private static func combineMarks(_ phone: PhoneState, _ desktop: DesktopState, isFirst: Bool, _ newID: () -> String, _ plan: inout Plan) {
        plan.unusable = Set(desktop.marks.filter { !$0.isUsable }.map(\.uid))
        let theirs = Dictionary(uniqueKeysWithValues: desktop.marks.map { ($0.uid, $0) })
        plan.desktopBefore = theirs
        plan.phoneBefore = Dictionary(uniqueKeysWithValues: phone.marks.map { ($0.uid, $0) })
        if isFirst {
            // Exactly the same on both sides becomes one, with the desktop's ID.
            var spare = desktop.marks.filter { plan.phoneBefore[$0.uid] == nil && $0.isUsable }
            for mark in phone.marks where theirs[mark.uid] == nil {
                guard let i = spare.firstIndex(where: { $0.sameContent(as: mark) }) else { continue }
                plan.renamed[mark.uid] = spare.remove(at: i).uid
            }
        }
        plan.phoneAfter = plan.renamedBefore
        plan.desktopAfter = theirs
        let mine = plan.phoneAfter
        // Marks both have go first, so a copy left by a lost reply is still free to be matched.
        let both = Set(mine.keys).intersection(theirs.keys)
        let rest = Set(mine.keys).symmetricDifference(theirs.keys)
        for uid in both.sorted() + rest.sorted() where !plan.unusable.contains(uid) {
            let before = plan.base.marks[uid]
            switch (mine[uid], theirs[uid]) {
            case (let my?, let their?):
                if my == their { continue }
                if my == before {
                    plan.phoneAfter[uid] = their
                } else if their == before {
                    plan.desktopAfter[uid] = my
                    plan.changes.put.append(my)
                } else { // changed on both: keep both
                    var copy = my
                    // After a lost reply the desktop may hold this copy already.
                    let there = desktop.marks.first {
                        $0.sameContent(as: my) && mine[$0.uid] == nil && plan.base.marks[$0.uid] == nil && plan.phoneAfter[$0.uid] == nil
                    }
                    copy.uid = there?.uid ?? newID()
                    plan.renamed[plan.renamed.first { $0.value == uid }?.key ?? uid] = copy.uid
                    plan.phoneAfter[copy.uid] = copy
                    plan.phoneAfter[uid] = their
                    if there == nil {
                        plan.desktopAfter[copy.uid] = copy
                        plan.changes.put.append(copy)
                    }
                }
            case (let my?, nil):
                if my == before {
                    plan.phoneAfter[uid] = nil
                } else {
                    plan.desktopAfter[uid] = my
                    plan.changes.put.append(my)
                }
            case (nil, let their?):
                if their == before {
                    plan.desktopAfter[uid] = nil
                    plan.changes.delete.append(uid)
                } else {
                    plan.phoneAfter[uid] = their
                }
            case (nil, nil): break
            }
        }
    }
}

// MARK: Running one

enum SyncFailure: LocalizedError, Equatable {
    case badCode, noAnswer, refused, wrongDesktop, unreadable, keepsChanging, keychain

    var errorDescription: String? {
        switch self {
        case .badCode: "That isn't a sync code from your desktop."
        case .noAnswer: "Your desktop didn't answer. Check that sync is turned on there, that both are on the same Wi-Fi, and that Decentral IA may use the local network in this iPhone's Settings. If the desktop's address has changed, scan a new code."
        case .refused: "Your desktop didn't accept this iPhone. The code may be old or already used. Show a new one on the desktop and scan it."
        case .wrongDesktop: "Something answered, but it isn't your desktop. Nothing was sent to it."
        case .unreadable: "Your desktop sent something this iPhone couldn't read. Make sure both apps are up to date."
        case .keepsChanging: "Things kept changing while syncing. Try again in a moment."
        case .keychain: "This iPhone couldn't save the pairing."
        }
    }
}

/// The desktop, or a stand-in for it in tests.
protocol SyncPeer {
    func state() async throws -> Sync.DesktopState
    /// Nil when the desktop has changed since that state.
    func apply(_ changes: Sync.Changes) async throws -> Sync.Applied?
}

extension Sync {
    struct Outcome {
        var toDesktop = 0
        var toPhone = 0
        var waitingHere = 0
        var waitingThere = 0
        /// What a device couldn't take, by name.
        var skipped: [String] = []
        var conflicts: [Conflict] = []
    }

    @MainActor
    static func run(store: Store, peer: SyncPeer, choices: [Conflict: Side] = [:]) async throws -> Outcome {
        var outcome = Outcome()
        for _ in 0..<4 {
            let desktop = try await peer.state()
            let plan = try merge(phone: try store.syncState(), desktop: desktop, base: try store.syncBase(), choices: choices)
            guard let applied = try await peer.apply(plan.changes) else { continue }
            outcome.toDesktop += plan.changes.reviews.count + plan.changes.put.count + plan.changes.delete.count
                - applied.reviews.count - applied.marks.count
            // If something here changed meanwhile, nothing is saved. The desktop has moved on, so the next try combines.
            guard try store.finish(plan, base: plan.newBase(store: desktop.store, after: applied)) else { continue }
            outcome.toPhone = plan.phoneChanges
            (outcome.waitingHere, outcome.waitingThere) = (plan.waitingHere, plan.waitingThere)
            outcome.conflicts = plan.conflicts
            outcome.skipped = plan.pairs.filter { applied.reviews.contains($0.desktopID) }.map { "Your review of “\($0.item.report.details)”" }
                + applied.marks.union(plan.unusable).compactMap { plan.phoneAfter[$0]?.title ?? plan.desktopBefore[$0]?.title }.sorted()
            return outcome
        }
        throw SyncFailure.keepsChanging
    }
}
