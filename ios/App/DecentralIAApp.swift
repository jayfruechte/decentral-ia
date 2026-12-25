import MapLibre
import SwiftUI

@main
struct DecentralIAApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var phase

    init() {
        OfflineOnly.enforce()
        _model = State(initialValue: Self.makeModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(model)
        }
        .onChange(of: phase) { _, now in
            if now == .active { model.returned() }
            // A glance at a notification isn't leaving, but the background is.
            if now != .inactive { model.followLocation(onScreen: now == .active) }
        }
    }

    private static func makeModel() -> AppModel {
        let folder = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let streets = MapPackage.url("streets.json")
        #if DEBUG
        // -demo YES plays a scripted radio into its own database. -demoReset YES clears that database first.
        if UserDefaults.standard.bool(forKey: "demo") {
            let database = folder.appending(path: "demo.sqlite")
            if UserDefaults.standard.bool(forKey: "demoReset") {
                for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: database.path + suffix) }
            }
            let model = AppModel(bluetooth: DemoRadio(), database: database, streets: streets)
            if UserDefaults.standard.bool(forKey: "demoReset") { model.addDemoCoverage() }
            model.start()
            return model
        }
        #endif
        let model = AppModel(bluetooth: BluetoothRadio(), database: folder.appending(path: "reports.sqlite"), streets: streets)
        // Reconnect right away, and when iOS relaunches the app for Bluetooth. A new person isn't asked until they search.
        if NetworkRadio.hasSavedRadio || BluetoothRadio.hasSavedRadio { model.start() }
        #if DEBUG
        // -wifi 127.0.0.1 connects straight to the test mesh on this Mac.
        if let address = UserDefaults.standard.string(forKey: "wifi") { model.connectWiFi(address: address) }
        #endif
        return model
    }
}

/// The map library can load maps from the internet. This makes that impossible: every web request it tries is refused.
enum OfflineOnly {
    static func enforce() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Refuse.self]
        MLNNetworkConfiguration.sharedManager.sessionConfiguration = configuration
    }

    private final class Refuse: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            print("OFFLINE-ONLY refused \(request.url?.absoluteString ?? "a request")")
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
        override func stopLoading() {}
    }
}
