import SwiftUI

struct ComposeReport: View {
    private enum Source: Hashable { case gps, map, none }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var category = Category.road.rawValue
    @State private var description = ""
    @State private var source = Source.gps
    @State private var point: Coordinate?
    @State private var picking = false
    @State private var confirmingPublic = false
    @State private var error: String?
    @State private var location = LocationProvider()
    @State private var sign = true

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                form(now: context.date)
                    .onChange(of: context.date) { _, now in location.refreshIfAgeing(at: now) }
            }
            .navigationTitle("New report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Send") { send() }.disabled(!ready) }
            }
            .sheet(isPresented: $picking) {
                PointPicker(start: point ?? location.fix()) { point = $0 }
            }
            .alert("Send on a public channel?", isPresented: $confirmingPublic) {
                Button("Send") { send(publicConfirmed: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Anyone can read \(model.channel?.title ?? "this channel")\(source == .none ? "" : ", including the location").")
            }
            .onAppear { location.start() }
            .onDisappear { location.stop() }
        }
    }

    private var place: Coordinate? {
        switch source {
        case .gps: location.fix()
        case .map: point
        case .none: nil
        }
    }

    private var signing: Bool { sign && model.identity != nil }
    /// Signing adds a report ID to the text, which leaves less room.
    private var limit: Int { signing ? Compose.maxBytes - DIA1.suffixBytes : Compose.maxBytes }

    private var ready: Bool {
        model.channel != nil && !Compose.oneLine(description).isEmpty && (source == .none || place != nil)
            && Compose.bytes(text) <= limit
    }

    private var text: String { Compose.report(category, description: description, at: place) }

    private func form(now: Date) -> some View {
        Form {
            Section {
                Picker("Category", selection: $category) {
                    ForEach(Compose.categories.map(CategoryChoice.init) + model.customCategories.map(CategoryChoice.init)) {
                        Label($0.title, systemImage: $0.symbol).tag($0.id)
                    }
                }
                .pickerStyle(.navigationLink) // room for long names at large text sizes
                TextField("What's happening? Keep it short.", text: $description, axis: .vertical).lineLimit(2...5)
            }
            Section("Location") {
                Picker("Location", selection: $source) {
                    Text("My position").tag(Source.gps)
                    Text("On the map").tag(Source.map)
                    Text("None").tag(Source.none)
                }
                .pickerStyle(.segmented)
                switch source {
                case .gps:
                    if let fix = location.fix(at: now) {
                        Text(String(format: "%.5f, %.5f", fix.latitude, fix.longitude))
                    } else {
                        Text(location.problem).foregroundStyle(.secondary)
                    }
                case .map:
                    if let point { Text(String(format: "%.5f, %.5f", point.latitude, point.longitude)) }
                    Button(point == nil ? "Choose a point" : "Change point") { picking = true }
                case .none:
                    Text("No location will be sent.").foregroundStyle(.secondary)
                }
            }
            Section {
                if model.identity != nil {
                    Toggle("Sign this report", isOn: $sign)
                } else {
                    NavigationLink("Set up signing") { ContactsScreen() }
                }
            } footer: {
                Text("Signing lets people who have your contact code see that it came from your phone. It takes a second radio message.")
            }
            Section {
                if source == .none || place != nil {
                    Text(text).font(.callout.monospaced())
                }
            } header: {
                Text("What will be sent")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(Compose.bytes(text)) of \(limit) bytes")
                        .foregroundStyle(Compose.bytes(text) > limit ? .red : .secondary)
                    if let channel = model.channel {
                        Text("Goes to \(channel.title) (\(channel.isPrivate ? "private key" : "public")). \(signing ? "" : "It isn't signed, and ")\(signing ? "Nothing" : "nothing") confirms anyone received it.")
                    } else {
                        Text("Connect a radio once to choose a channel.")
                    }
                    if !model.isConnected { Text("No radio connected. It will wait, and you'll be asked if it gets more than 15 minutes old.") }
                    Text("This app can't summon help. In an emergency, call 911 or your local emergency number.")
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
        }
    }

    private func send(publicConfirmed: Bool = false) {
        // Read the position again now: the one on screen may have aged out.
        let place = place
        if source != .none, place == nil { return error = "There's no current position to send." }
        do {
            try model.sendReport(category, description: description, at: place, sign: signing, publicConfirmed: publicConfirmed)
            dismiss()
        } catch is Outbox.NeedsPublicConfirmation {
            confirmingPublic = true
        } catch let problem as Compose.Problem {
            error = problem.message
        } catch {
            self.error = "It couldn't be queued. (\(error))"
        }
    }
}
