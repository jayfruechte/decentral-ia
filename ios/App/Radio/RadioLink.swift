import Foundation

struct FoundRadio: Identifiable, Equatable {
    var id: UUID
    var name: String
    var strength: Int
}

enum LinkState: Equatable {
    case off(String)
    case idle
    case connecting(String)
    case reconnecting(String)
    case loading(String)
    case connected(String)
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
}
