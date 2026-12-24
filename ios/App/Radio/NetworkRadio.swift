import Foundation
import Network

/// Splits a network stream into messages. Each one starts with 0x94 0xC3 and a two-byte length.
struct FrameReader {
    static let longest = 512
    private var buffer: [UInt8] = []

    mutating func add(_ data: Data) -> [Data] {
        buffer.append(contentsOf: data)
        var messages: [Data] = []
        var at = 0
        while buffer.count - at >= 4 {
            guard buffer[at] == 0x94, buffer[at + 1] == 0xC3 else { at += 1; continue }
            let length = Int(buffer[at + 2]) << 8 | Int(buffer[at + 3])
            guard length <= Self.longest else { at += 1; continue }
            guard buffer.count - at >= 4 + length else { break }
            messages.append(Data(buffer[(at + 4)..<(at + 4 + length)]))
            at += 4 + length
        }
        buffer.removeFirst(at)
        return messages
    }

    static func frame(_ message: Data) -> Data {
        Data([0x94, 0xC3, UInt8(message.count >> 8), UInt8(message.count & 0xFF)]) + message
    }
}

/// Talks to a radio, or the test mesh in tools/testmesh, on the same Wi-Fi network.
///
/// iOS pauses network connections soon after the app leaves the screen, so unlike Bluetooth this
/// only receives while the app is open. It reconnects when the app comes back.
final class NetworkRadio: RadioLink {
    private enum Key { static let saved = "savedNetworkRadio" }
    private static let service = "_meshtastic._tcp"
    static let port: UInt16 = 4403

    var onState: ((LinkState) -> Void)?
    var onFound: (([FoundRadio]) -> Void)?
    var onData: ((Data) -> Void)?

    private var browser: NWBrowser?
    private var found: [String: UUID] = [:]
    private var connection: NWConnection?
    private var frames = FrameReader()
    private var retry: DispatchWorkItem?
    private var heartbeat: Timer?

    /// "service:NAME" for a radio found by searching, "host:ADDRESS" for one typed in.
    private var saved: String? {
        get { UserDefaults.standard.string(forKey: Key.saved) }
        set { UserDefaults.standard.set(newValue, forKey: Key.saved) }
    }
    private var name: String { saved.map { String($0.drop { $0 != ":" }.dropFirst()) } ?? "radio" }

    static var hasSavedRadio: Bool { UserDefaults.standard.string(forKey: Key.saved) != nil }

    /// Connects to the saved radio. Also called when the app comes back to the screen.
    func start() {
        guard saved != nil else { return }
        switch connection?.state {
        case .setup, .preparing, .ready: return // already there, or on the way
        default: break
        }
        open(again: connection != nil)
    }

    func scan() {
        stopScan()
        found = [:]
        let browser = NWBrowser(for: .bonjour(type: Self.service, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let radios = results.compactMap { result -> FoundRadio? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                let id = self.found[name] ?? UUID()
                self.found[name] = id
                return FoundRadio(id: id, name: name, strength: 0)
            }
            self.onFound?(radios.sorted { $0.name < $1.name })
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stopScan() {
        browser?.cancel()
        browser = nil
    }

    func connect(_ id: UUID) {
        guard let name = found.first(where: { $0.value == id })?.key else { return }
        stopScan()
        saved = "service:" + name
        open(again: false)
    }

    func connect(address: String) {
        stopScan()
        saved = "host:" + address
        open(again: false)
    }

    func forget() {
        stopScan()
        saved = nil
        close()
        onState?(.idle)
    }

    func configured() { onState?(.connected(name)) }

    /// TCP only tells us this phone's network stack took the bytes; the radio's own answer comes separately.
    func send(_ message: Data, done: @escaping (SendResult) -> Void) {
        guard let connection, connection.state == .ready else { return done(.notSent) }
        connection.send(content: FrameReader.frame(message), completion: .contentProcessed { error in
            done(error == nil ? .sent : .uncertain)
        })
    }

    private func close() {
        retry?.cancel()
        retry = nil
        heartbeat?.invalidate()
        heartbeat = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        frames = FrameReader()
    }

    private func open(again: Bool) {
        close()
        guard let saved, let endpoint = Self.endpoint(saved) else { return }
        onState?(again ? .reconnecting(name) : .connecting(name))
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 8
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        // A radio is on the local network. Never look for it over cellular.
        parameters.prohibitedInterfaceTypes = [.cellular]
        let connection = NWConnection(to: endpoint, using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, connection === self.connection else { return }
            switch state {
            case .ready: self.greet(connection)
            case .waiting, .failed: self.tryAgain()
            default: break
            }
        }
        connection.start(queue: .main)
    }

    static func endpoint(_ saved: String) -> NWEndpoint? {
        if saved.hasPrefix("service:") {
            return .service(name: String(saved.dropFirst(8)), type: service, domain: "local.", interface: nil)
        }
        let address = saved.dropFirst(5).trimmingCharacters(in: .whitespaces)
        let parts = address.split(separator: ":", omittingEmptySubsequences: false)
        guard let host = parts.first, !host.isEmpty, parts.count <= 2 else { return nil }
        guard parts.count == 2 else { return .hostPort(host: .init(String(host)), port: .init(integerLiteral: port)) }
        guard let number = UInt16(parts[1]), number > 0 else { return nil }
        return .hostPort(host: .init(String(host)), port: .init(integerLiteral: number))
    }

    private func greet(_ connection: NWConnection) {
        onState?(.loading(name))
        send(ToRadio.wantConfig(.random(in: 100_000...UInt32.max)), on: connection)
        receive(on: connection)
        // Radios drop a network connection that stays silent for 15 minutes.
        heartbeat = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self, weak connection] _ in
            if let connection { self?.send(ToRadio.heartbeat, on: connection) }
        }
    }

    private func send(_ message: Data, on connection: NWConnection) {
        connection.send(content: FrameReader.frame(message), completion: .contentProcessed { _ in })
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self, weak connection] data, _, done, error in
            guard let self, let connection, connection === self.connection else { return }
            if let data {
                for message in self.frames.add(data) { self.onData?(message) }
            }
            if done || error != nil { self.tryAgain() } else { self.receive(on: connection) }
        }
    }

    private func tryAgain() {
        close()
        onState?(.reconnecting(name))
        let work = DispatchWorkItem { [weak self] in self?.open(again: true) }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }
}
