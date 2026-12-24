import SwiftUI

struct RootView: View {
    enum Tab { case map, reports, radio }
    @Environment(AppModel.self) private var model
    @State private var tab = Tab.map

    var body: some View {
        @Bindable var model = model
        TabView(selection: $tab) {
            MapScreen(openRadio: { tab = .radio })
                .tabItem { Label("Map", systemImage: "map") }.tag(Tab.map)
            ReportsScreen(showOnMap: { model.selected = $0; tab = .map })
                .tabItem { Label("Reports", systemImage: "list.bullet") }.tag(Tab.reports)
                .badge(model.toReview.count)
            RadioScreen()
                .tabItem { Label("Radio", systemImage: "antenna.radiowaves.left.and.right") }.tag(Tab.radio)
        }
        .onAppear {
            #if DEBUG
            switch UserDefaults.standard.string(forKey: "tab") {
            case "reports": tab = .reports
            case "radio": tab = .radio
            default: break
            }
            #endif
        }
    }
}

struct MapScreen: View {
    @Environment(AppModel.self) private var model
    var openRadio: () -> Void

    var body: some View {
        @Bindable var model = model
        OfflineMap(reports: model.onMap, selected: $model.selected)
            .ignoresSafeArea(edges: .top)
            .overlay(alignment: .top) {
                Button(action: openRadio) { LinkLabel(state: model.link).font(.subheadline.weight(.medium)) }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2) // leave room for the map
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
            }
            .overlay(alignment: .bottomLeading) {
                Text("© OpenStreetMap contributors").font(.caption2).dynamicTypeSize(...DynamicTypeSize.accessibility1).foregroundStyle(.black.opacity(0.75))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                    .padding(6)
            }
            .sheet(item: $model.selected) { ReportDetail(report: $0).presentationDetents([.medium, .large]) }
    }
}

struct LinkLabel: View {
    var state: LinkState

    var body: some View {
        switch state {
        case .off: Label("Radio not connected", systemImage: "exclamationmark.circle.fill")
        case .idle: Label("Connect a radio", systemImage: "antenna.radiowaves.left.and.right.slash")
        case .connecting(let name): Label("Connecting to \(name)", systemImage: "ellipsis.circle")
        case .reconnecting(let name): Label("Looking for \(name)", systemImage: "arrow.clockwise.circle")
        case .loading(let name): Label("Loading from \(name)", systemImage: "arrow.down.circle")
        case .connected(let name): Label(name, systemImage: "checkmark.circle.fill")
        }
    }
}

struct ReportsScreen: View {
    @Environment(AppModel.self) private var model
    var showOnMap: (Report) -> Void
    @State private var opened: Report?

    var body: some View {
        NavigationStack {
            List {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                if !model.toReview.isEmpty {
                    Section("Needs a location") {
                        ForEach(model.toReview) { report in
                            Button { opened = report } label: { ReportRow(report: report) }
                        }
                    }
                }
                if !model.onMap.isEmpty {
                    Section("On the map") {
                        ForEach(model.onMap) { report in
                            Button { showOnMap(report) } label: { ReportRow(report: report) }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .overlay {
                if model.reports.isEmpty, model.problem == nil {
                    ContentUnavailableView("No reports yet", systemImage: "tray",
                                           description: Text("Reports appear here when your radio hears one, such as “#FIRE 6th & University”."))
                }
            }
            .navigationTitle("Reports")
            .sheet(item: $opened) { ReportDetail(report: $0).presentationDetents([.medium, .large]) }
        }
    }
}

struct ReportRow: View {
    var report: Report
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let large = textSize.isAccessibilitySize
        let outer = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        let heading = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        outer {
            Image(systemName: report.category.symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(report.category.color, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                heading {
                    Text(report.title).font(.headline)
                    if !large { Spacer() }
                    Text(report.observedAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                }
                Text(report.text).font(.subheadline)
                if case .needsReview(let why) = report.placement {
                    Text(why).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ReportDetail: View {
    var report: Report

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(report.title, systemImage: report.category.symbol).font(.title2.bold())
                        .foregroundStyle(report.category.color)
                    Text(report.text).font(.body).textSelection(.enabled)
                }
                .padding(.vertical, 4)
                if report.category == .sos {
                    Text("This is an unverified message. This app can't summon help. In an emergency, call 911.").font(.callout.bold())
                }
            }
            Section {
                LabeledContent("Status", value: "Pending · Unverified")
                LabeledContent("Source", value: report.source == .radioSigned ? "Radio-signed" : "Unsigned")
                LabeledContent("From", value: report.senderName)
                LabeledContent("Heard", value: report.observedAt.formatted(date: .abbreviated, time: .shortened))
                switch report.placement {
                case .placed(let place):
                    LabeledContent("Location", value: String(format: "%.5f, %.5f", place.latitude, place.longitude))
                    if let note = report.placeNote { Text(note).font(.footnote).foregroundStyle(.secondary) }
                case .needsReview(let why):
                    LabeledContent("Location", value: why)
                }
            } footer: {
                Text("Nobody has checked this report. Unsigned means the sender's name could be faked.")
            }
        }
    }
}

struct RadioScreen: View {
    @Environment(AppModel.self) private var model
    @State private var searching = false
    @State private var searchingWiFi = false
    @State private var address = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LinkLabel(state: model.link)
                    if case .off(let why) = model.link { Text(why).font(.callout).foregroundStyle(.secondary) }
                }
                if hasRadio {
                    if !model.channels.isEmpty { channelSection }
                    Section { Button("Forget this radio", role: .destructive) { model.forgetRadio() } }
                } else {
                    Section("Bluetooth") {
                        Button(searching ? "Searching…" : "Search for radios") {
                            searching = true
                            model.scan()
                        }
                        .disabled(searching)
                        ForEach(model.found) { radio in
                            Button {
                                searching = false
                                model.connect(radio)
                            } label: {
                                LabeledContent(radio.name, value: radio.strength > -70 ? "Strong" : "Weak")
                            }
                        }
                    }
                    Section {} footer: {
                        Text("Works with Meshtastic radios. Close the Meshtastic app first: a radio connects to one app at a time.")
                    }
                    wiFiSection
                }
                Section("About") {
                    Text("Decentral IA is not an emergency service and does not contact 911. In an emergency, call 911.")
                    Text("Free software under the GNU GPL, version 3. Map data © OpenStreetMap contributors, under the Open Database License.")
                    Text("Meshtastic® is a registered trademark of Meshtastic LLC. This app is not affiliated with or endorsed by the Meshtastic project.")
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Radio")
            .onDisappear {
                searching = false
                searchingWiFi = false
                model.stopScan()
            }
            .onChange(of: model.link) { _, state in if case .off = state { searching = false } }
        }
    }

    private var wiFiSection: some View {
        Section {
            Button(searchingWiFi ? "Searching…" : "Search this Wi-Fi") {
                searchingWiFi = true
                model.scanWiFi()
            }
            .disabled(searchingWiFi)
            ForEach(model.foundOnWiFi) { radio in
                Button(radio.name) {
                    searchingWiFi = false
                    model.connectWiFi(radio)
                }
            }
            HStack {
                TextField("Or type an address", text: $address)
                    .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit(connectToAddress)
                Button("Connect", action: connectToAddress).disabled(!addressIsValid).buttonStyle(.borderless)
            }
        } header: {
            Text("Wi-Fi")
        } footer: {
            Text("For a radio on your network, or the test mesh on your computer. Wi-Fi only receives while this app is open.")
        }
    }

    private var addressIsValid: Bool { NetworkRadio.endpoint("host:" + address) != nil }

    private func connectToAddress() {
        guard addressIsValid else { return }
        searchingWiFi = false
        model.connectWiFi(address: address.trimmingCharacters(in: .whitespaces))
    }

    private var hasRadio: Bool {
        switch model.link {
        case .off, .idle: false
        default: true
        }
    }

    private var channelSection: some View {
        Section {
            ForEach(model.channels) { channel in
                Button { model.listen(to: channel) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(channel.title)
                            Text(channel.isPrivate ? "Private key" : "Public: anyone can read and post")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if channel == model.channel { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(channel == model.channel ? .isSelected : [])
            }
        } header: {
            Text("Listen for reports on")
        } footer: {
            Text("Everyone with a channel's key can read everything sent on it.")
        }
    }
}
