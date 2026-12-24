import Foundation
import Observation

@MainActor @Observable
final class AppModel {
    private(set) var reports: [Report] = []
    private(set) var link: LinkState = .idle
    private(set) var found: [FoundRadio] = []
    private(set) var foundOnWiFi: [FoundRadio] = []
    private(set) var channels: [RadioChannel] = []
    private(set) var channel: RadioChannel?
    /// Something went wrong that the person should know about.
    private(set) var problem: String?
    var selected: Report?

    var toReview: [Report] { reports.filter { $0.coordinate == nil } }
    var onMap: [Report] { reports.filter { $0.coordinate != nil } }

    @ObservationIgnored private var store: Store?
    @ObservationIgnored private var inbox: Inbox?
    @ObservationIgnored private let bluetooth: RadioLink
    @ObservationIgnored private let network: NetworkRadio
    /// The one in use. Only its messages are listened to.
    @ObservationIgnored private var radio: RadioLink
    @ObservationIgnored private var incoming: [RadioChannel] = []
    private static let channelKey = "reportChannel"

    init(bluetooth: RadioLink, network: NetworkRadio = NetworkRadio(), database: URL?, streets: URL?) {
        self.bluetooth = bluetooth
        self.network = network
        radio = NetworkRadio.hasSavedRadio ? network : bluetooth
        do {
            let store = try Store(url: database)
            var index: StreetIndex?
            if let streets { index = try StreetIndex(json: Data(contentsOf: streets)) }
            self.store = store
            inbox = Inbox(store: store, streets: index)
            reports = try store.reports()
        } catch {
            problem = "Reports can't be saved on this phone right now. (\(error))"
        }
        bluetooth.onFound = { [weak self] found in MainActor.assumeIsolated { self?.found = found } }
        network.onFound = { [weak self] found in MainActor.assumeIsolated { self?.foundOnWiFi = found } }
        use(radio)
    }

    func start() { radio.start() }

    func scan() {
        use(bluetooth)
        bluetooth.scan()
    }
    func scanWiFi() { network.scan() }
    func stopScan() {
        bluetooth.stopScan()
        network.stopScan()
        foundOnWiFi = []
    }

    func connect(_ found: FoundRadio) {
        use(bluetooth)
        bluetooth.connect(found.id)
    }
    func connectWiFi(_ found: FoundRadio) {
        use(network)
        network.connect(found.id)
    }
    func connectWiFi(address: String) {
        use(network)
        network.connect(address: address)
    }

    func forgetRadio() {
        radio.forget()
        channels = []
        channel = nil
    }

    private func use(_ next: RadioLink) {
        for link in [bluetooth, network] as [RadioLink] {
            link.onState = nil
            link.onData = nil
        }
        radio = next
        next.onState = { [weak self] state in MainActor.assumeIsolated { self?.link = state } }
        next.onData = { [weak self] data in MainActor.assumeIsolated { self?.receive(data) } }
    }

    /// The app is on screen again. Bluetooth keeps itself connected; Wi-Fi doesn't.
    func returned() {
        if radio === network { network.start() }
    }

    func listen(to channel: RadioChannel) {
        self.channel = channel
        UserDefaults.standard.set(channel.title, forKey: Self.channelKey)
    }

    func receive(_ data: Data) {
        // A message we can't read is skipped: one bad packet must not stop the ones after it.
        guard let message = try? FromRadio(data), let inbox else { return }
        do {
            switch message {
            case .packet(let packet): if try inbox.receive(packet, channel: channel) { try refresh() }
            case .node(let node): try inbox.receive(node)
            case .channel(let channel): if channel.isEnabled { incoming.append(channel) }
            case .configComplete:
                chooseChannel()
                try refresh()
                radio.configured()
            case .myNode: incoming = []
            case .rebooted, .other: break
            }
        } catch is ProtoReader.Failure {
            return
        } catch {
            problem = "A message couldn't be saved. (\(error))"
        }
    }

    /// The channel picked last time, else the first private one, else the primary channel.
    private func chooseChannel() {
        channels = incoming
        let saved = UserDefaults.standard.string(forKey: Self.channelKey)
        channel = channels.first { $0.title == saved } ?? channels.first { $0.isPrivate } ?? channels.first { $0.isPrimary }
    }

    private func refresh() throws {
        guard let store else { return }
        reports = try store.reports()
        if let id = selected?.id { selected = reports.first { $0.id == id } }
    }
}
