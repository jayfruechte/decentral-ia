import Foundation

struct FoundRadio: Identifiable, Equatable {
    var id: UUID
    var name: String
    /// Nil when the radio wasn't heard, only known to be connected.
    var strength: Int?
    /// This iPhone is already connected to it, usually through another app.
    var inUse = false
}

/// What a search has turned up so far. A connected radio usually stops announcing itself, so hearing
/// announcements isn't enough: the ones this iPhone already holds have to be added.
struct RadioSearch: Equatable {
    private var radios: [UUID: FoundRadio] = [:]

    var list: [FoundRadio] { radios.values.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) } }

    mutating func heard(_ id: UUID, name: String, strength: Int) {
        radios[id] = FoundRadio(id: id, name: name, strength: strength, inUse: radios[id]?.inUse ?? false)
    }

    /// Everything connected right now. A radio that was let go stays listed: it may not be announced a second time.
    mutating func connected(_ now: [UUID: String]) {
        for id in radios.keys { radios[id]?.inUse = now[id] != nil }
        for (id, name) in now where radios[id] == nil {
            radios[id] = FoundRadio(id: id, name: name, strength: nil, inUse: true)
        }
    }
}

enum LinkState: Equatable {
    case off(String)
    case idle
    case connecting(String)
    case reconnecting(String)
    case loading(String)
    case connected(String)
}

/// How handing one message to the radio went.
enum SendResult: Equatable {
    case sent
    /// Nothing left the phone, so it can simply wait.
    case notSent
    /// It may or may not have arrived.
    case uncertain
    case failed
}

/// A connection to one radio. Bluetooth in the app, scripted bytes in the demo.
protocol RadioLink: AnyObject {
    var onState: ((LinkState) -> Void)? { get set }
    var onFound: (([FoundRadio]) -> Void)? { get set }
    /// One message from the radio, still encoded.
    var onData: ((Data) -> Void)? { get set }

    func start()
    func scan()
    func stopScan()
    func connect(_ id: UUID)
    func forget()
    /// The radio finished sending its details and channels.
    func configured()
    /// Hands one encoded message to the radio. `done` is called once, on the main thread.
    func send(_ message: Data, done: @escaping (SendResult) -> Void)
}
